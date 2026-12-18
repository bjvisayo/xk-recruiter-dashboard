-- XK Recruiter Dashboard
-- Migration 0008: processing jobs
--
-- This migration intentionally contains only the durable CV/assessment
-- processing queue, its indexes, and trusted queue/recovery operations. It
-- does not add integration sync, email tasks, RLS, Storage, authentication,
-- or processing-job activity-log actions.

CREATE TABLE public.processing_jobs (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  job_type text NOT NULL,
  application_id uuid NOT NULL,
  cv_version_id uuid,
  assessment_id uuid,
  status text NOT NULL DEFAULT 'queued',
  priority integer NOT NULL DEFAULT 0,
  attempt_count integer NOT NULL DEFAULT 0,
  max_attempts integer NOT NULL DEFAULT 3,
  available_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  locked_at timestamptz,
  locked_by text,
  lease_expires_at timestamptz,
  claim_token uuid,
  idempotency_key text NOT NULL,
  last_error_code text,
  last_error_summary text,
  completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT processing_jobs_pkey
    PRIMARY KEY (id),
  CONSTRAINT processing_jobs_application_fkey
    FOREIGN KEY (application_id)
    REFERENCES public.applications (id)
    ON DELETE RESTRICT,
  CONSTRAINT processing_jobs_cv_application_fkey
    FOREIGN KEY (cv_version_id, application_id)
    REFERENCES public.cv_versions (id, application_id)
    ON DELETE RESTRICT,
  CONSTRAINT processing_jobs_assessment_application_fkey
    FOREIGN KEY (assessment_id, application_id)
    REFERENCES public.assessments (id, application_id)
    ON DELETE RESTRICT,
  CONSTRAINT processing_jobs_job_type_check
    CHECK (job_type IN ('extract_cv', 'assess_application')),
  CONSTRAINT processing_jobs_job_shape_check
    CHECK (
      (
        job_type = 'extract_cv'
        AND cv_version_id IS NOT NULL
        AND assessment_id IS NULL
      )
      OR (
        job_type = 'assess_application'
        AND cv_version_id IS NULL
        AND assessment_id IS NOT NULL
      )
    ),
  CONSTRAINT processing_jobs_status_check
    CHECK (
      status IN (
        'queued',
        'processing',
        'retry_wait',
        'completed',
        'needs_manual_review',
        'failed'
      )
    ),
  CONSTRAINT processing_jobs_attempt_count_check
    CHECK (attempt_count >= 0 AND attempt_count <= max_attempts),
  CONSTRAINT processing_jobs_max_attempts_check
    CHECK (max_attempts BETWEEN 1 AND 10),
  CONSTRAINT processing_jobs_idempotency_key_check
    CHECK (
      pg_catalog.btrim(idempotency_key) <> ''
      AND pg_catalog.char_length(idempotency_key) <= 256
    ),
  CONSTRAINT processing_jobs_worker_id_check
    CHECK (
      locked_by IS NULL
      OR (
        pg_catalog.btrim(locked_by) <> ''
        AND pg_catalog.char_length(locked_by) <= 128
      )
    ),
  CONSTRAINT processing_jobs_error_code_check
    CHECK (
      last_error_code IS NULL
      OR pg_catalog.char_length(last_error_code) <= 128
    ),
  CONSTRAINT processing_jobs_error_summary_check
    CHECK (
      last_error_summary IS NULL
      OR pg_catalog.char_length(last_error_summary) <= 500
    ),
  CONSTRAINT processing_jobs_lock_shape_check
    CHECK (
      (
        status = 'processing'
        AND locked_at IS NOT NULL
        AND locked_by IS NOT NULL
        AND lease_expires_at IS NOT NULL
        AND claim_token IS NOT NULL
      )
      OR (
        status <> 'processing'
        AND locked_at IS NULL
        AND locked_by IS NULL
        AND lease_expires_at IS NULL
        AND claim_token IS NULL
      )
    ),
  CONSTRAINT processing_jobs_lease_order_check
    CHECK (
      lease_expires_at IS NULL
      OR locked_at IS NULL
      OR lease_expires_at > locked_at
    ),
  CONSTRAINT processing_jobs_completed_at_check
    CHECK (
      (status = 'completed' AND completed_at IS NOT NULL)
      OR (status <> 'completed' AND completed_at IS NULL)
    )
);

CREATE UNIQUE INDEX processing_jobs_idempotency_key_uq
  ON public.processing_jobs (idempotency_key);

CREATE INDEX processing_jobs_claim_available_priority_idx
  ON public.processing_jobs (
    available_at,
    priority DESC,
    created_at,
    id
  )
  WHERE status IN ('queued', 'retry_wait');

CREATE INDEX processing_jobs_expired_lease_idx
  ON public.processing_jobs (lease_expires_at, id)
  WHERE status = 'processing';

CREATE INDEX processing_jobs_application_created_at_idx
  ON public.processing_jobs (application_id, created_at DESC);

CREATE INDEX processing_jobs_cv_version_created_at_idx
  ON public.processing_jobs (cv_version_id, created_at DESC);

CREATE INDEX processing_jobs_assessment_created_at_idx
  ON public.processing_jobs (assessment_id, created_at DESC);

CREATE TRIGGER processing_jobs_set_updated_at
  BEFORE UPDATE ON public.processing_jobs
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE OR REPLACE FUNCTION public.processing_jobs_retry_delay(
  p_attempt_count integer
)
RETURNS interval
LANGUAGE plpgsql
SET search_path = ''
AS $function$
DECLARE
  v_seconds integer;
BEGIN
  IF p_attempt_count <= 1 THEN
    v_seconds := 60;
  ELSIF p_attempt_count = 2 THEN
    v_seconds := 120;
  ELSIF p_attempt_count = 3 THEN
    v_seconds := 240;
  ELSIF p_attempt_count = 4 THEN
    v_seconds := 480;
  ELSIF p_attempt_count = 5 THEN
    v_seconds := 960;
  ELSIF p_attempt_count = 6 THEN
    v_seconds := 1920;
  ELSE
    v_seconds := 3600;
  END IF;

  RETURN pg_catalog.make_interval(secs => v_seconds);
END;
$function$;

CREATE OR REPLACE FUNCTION public.processing_jobs_reconcile_entity_terminal(
  p_job_id uuid,
  p_terminal_target text,
  p_error_code text,
  p_error_summary text
)
RETURNS text
LANGUAGE plpgsql
SET search_path = ''
AS $function$
DECLARE
  v_job public.processing_jobs%ROWTYPE;
  v_cv_status text;
  v_extracted_text text;
  v_assessment_status text;
BEGIN
  SELECT j.*
    INTO v_job
    FROM public.processing_jobs AS j
   WHERE j.id = p_job_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Processing job does not exist: %', p_job_id
      USING ERRCODE = '23503';
  END IF;

  IF p_terminal_target IS NULL
     OR p_terminal_target NOT IN ('failed', 'needs_manual_review') THEN
    RAISE EXCEPTION 'Unsupported terminal reconciliation target: %',
      p_terminal_target
      USING ERRCODE = '22023';
  END IF;

  IF v_job.job_type = 'extract_cv' THEN
    SELECT c.extraction_status, c.extracted_text
      INTO v_cv_status, v_extracted_text
      FROM public.cv_versions AS c
     WHERE c.id = v_job.cv_version_id
     FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'CV version does not exist: %', v_job.cv_version_id
        USING ERRCODE = '23503';
    END IF;

    IF v_cv_status = 'completed'
       AND v_extracted_text IS NOT NULL
       AND v_extracted_text ~ '[^[:space:]]' THEN
      RETURN 'completed';
    ELSIF v_cv_status = 'needs_manual_review' THEN
      RETURN 'needs_manual_review';
    ELSIF v_cv_status = 'failed' THEN
      RETURN 'failed';
    END IF;

    IF v_cv_status = 'pending' THEN
      PERFORM public.record_cv_extraction_result(
        v_job.cv_version_id,
        'processing',
        NULL,
        p_error_summary
      );
    ELSIF v_cv_status <> 'processing' THEN
      RAISE EXCEPTION 'CV version has unsupported recovery state: %',
        v_cv_status
        USING ERRCODE = '55000';
    END IF;

    PERFORM public.record_cv_extraction_result(
      v_job.cv_version_id,
      p_terminal_target,
      NULL,
      p_error_summary
    );

    RETURN p_terminal_target;
  END IF;

  SELECT a.status
    INTO v_assessment_status
    FROM public.assessments AS a
   WHERE a.id = v_job.assessment_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Assessment does not exist: %', v_job.assessment_id
      USING ERRCODE = '23503';
  END IF;

  IF v_assessment_status = 'completed' THEN
    RETURN 'completed';
  ELSIF v_assessment_status = 'needs_manual_review' THEN
    RETURN 'needs_manual_review';
  ELSIF v_assessment_status = 'failed' THEN
    RETURN 'failed';
  ELSIF v_assessment_status IN ('queued', 'processing') THEN
    PERFORM public.transition_assessment(
      v_job.assessment_id,
      p_terminal_target,
      p_error_code,
      p_error_summary
    );
    RETURN p_terminal_target;
  END IF;

  RAISE EXCEPTION 'Assessment has unsupported recovery state: %',
    v_assessment_status
    USING ERRCODE = '55000';
END;
$function$;

CREATE OR REPLACE FUNCTION public.processing_jobs_recover_one(
  p_job_id uuid
)
RETURNS text
LANGUAGE plpgsql
SET search_path = ''
AS $function$
DECLARE
  v_job public.processing_jobs%ROWTYPE;
  v_cv_status text;
  v_extracted_text text;
  v_assessment_status text;
  v_result_status text;
  v_now timestamptz;
BEGIN
  SELECT j.*
    INTO v_job
    FROM public.processing_jobs AS j
   WHERE j.id = p_job_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_now := pg_catalog.clock_timestamp();

  IF v_job.status <> 'processing'
     OR v_job.lease_expires_at IS NULL
     OR v_job.lease_expires_at > v_now THEN
    RETURN NULL;
  END IF;

  IF v_job.job_type = 'extract_cv' THEN
    SELECT c.extraction_status, c.extracted_text
      INTO v_cv_status, v_extracted_text
      FROM public.cv_versions AS c
     WHERE c.id = v_job.cv_version_id
     FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'CV version does not exist: %', v_job.cv_version_id
        USING ERRCODE = '23503';
    END IF;

    IF v_cv_status = 'completed'
       AND v_extracted_text IS NOT NULL
       AND v_extracted_text ~ '[^[:space:]]' THEN
      v_result_status := 'completed';
    ELSIF v_cv_status IN ('needs_manual_review', 'failed') THEN
      v_result_status := v_cv_status;
    ELSIF v_job.attempt_count < v_job.max_attempts THEN
      v_now := pg_catalog.clock_timestamp();

      UPDATE public.processing_jobs
         SET status = 'retry_wait',
             available_at = v_now + public.processing_jobs_retry_delay(v_job.attempt_count),
             last_error_code = 'lease_expired',
             last_error_summary = 'Worker lease expired before queue completion',
             locked_at = NULL,
             locked_by = NULL,
             lease_expires_at = NULL,
             claim_token = NULL
       WHERE id = v_job.id
         AND status = 'processing'
         AND claim_token = v_job.claim_token;
      RETURN 'retry_wait';
    ELSE
      v_result_status := public.processing_jobs_reconcile_entity_terminal(
        v_job.id,
        'needs_manual_review',
        'lease_expired_exhausted',
        'Processing lease expired after the maximum attempts'
      );
    END IF;
  ELSE
    SELECT a.status
      INTO v_assessment_status
      FROM public.assessments AS a
     WHERE a.id = v_job.assessment_id
     FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Assessment does not exist: %', v_job.assessment_id
        USING ERRCODE = '23503';
    END IF;

    IF v_assessment_status IN ('completed', 'needs_manual_review', 'failed') THEN
      v_result_status := CASE
        WHEN v_assessment_status = 'completed' THEN 'completed'
        ELSE v_assessment_status
      END;
    ELSIF v_job.attempt_count < v_job.max_attempts THEN
      v_now := pg_catalog.clock_timestamp();

      UPDATE public.processing_jobs
         SET status = 'retry_wait',
             available_at = v_now + public.processing_jobs_retry_delay(v_job.attempt_count),
             last_error_code = 'lease_expired',
             last_error_summary = 'Worker lease expired before queue completion',
             locked_at = NULL,
             locked_by = NULL,
             lease_expires_at = NULL,
             claim_token = NULL
       WHERE id = v_job.id
         AND status = 'processing'
         AND claim_token = v_job.claim_token;
      RETURN 'retry_wait';
    ELSE
      v_result_status := public.processing_jobs_reconcile_entity_terminal(
        v_job.id,
        'needs_manual_review',
        'lease_expired_exhausted',
        'Processing lease expired after the maximum attempts'
      );
    END IF;
  END IF;

  v_now := pg_catalog.clock_timestamp();

  UPDATE public.processing_jobs
     SET status = v_result_status,
         completed_at = CASE
           WHEN v_result_status = 'completed' THEN v_now
           ELSE NULL
         END,
         locked_at = NULL,
         locked_by = NULL,
         lease_expires_at = NULL,
         claim_token = NULL,
         last_error_code = CASE
           WHEN v_result_status = 'completed' THEN last_error_code
           ELSE 'lease_expired_exhausted'
         END,
   last_error_summary = CASE
           WHEN v_result_status = 'completed' THEN last_error_summary
           ELSE 'Processing lease expired after the maximum attempts'
         END
   WHERE id = v_job.id
     AND status = 'processing'
     AND claim_token = v_job.claim_token;

  RETURN v_result_status;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enqueue_processing_job(
  p_job_type text,
  p_application_id uuid,
  p_cv_version_id uuid,
  p_assessment_id uuid,
  p_priority integer,
  p_max_attempts integer,
  p_available_at timestamptz,
  p_idempotency_key text
)
RETURNS TABLE (
  job_id uuid,
  was_created boolean,
  job_status text,
  job_type text,
  application_id uuid,
  cv_version_id uuid,
  assessment_id uuid,
  attempt_count integer,
  max_attempts integer,
  available_at timestamptz,
  idempotency_key text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_job public.processing_jobs%ROWTYPE;
  v_key text;
  v_available_at timestamptz;
  v_created boolean := false;
BEGIN
  v_key := pg_catalog.btrim(p_idempotency_key);

  IF p_idempotency_key IS NULL
     OR v_key = ''
     OR pg_catalog.char_length(v_key) > 256 THEN
    RAISE EXCEPTION 'Idempotency key must be 1 to 256 characters'
      USING ERRCODE = '22023';
  END IF;

  IF p_job_type IS NULL
     OR p_job_type NOT IN ('extract_cv', 'assess_application') THEN
    RAISE EXCEPTION 'Unsupported processing job type: %', p_job_type
      USING ERRCODE = '22023';
  END IF;

  IF p_max_attempts IS NULL OR p_max_attempts NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'Maximum attempts must be between 1 and 10'
      USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.applications WHERE id = p_application_id
  ) THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id
      USING ERRCODE = '23503';
  END IF;

  IF p_job_type = 'extract_cv' THEN
    IF p_cv_version_id IS NULL OR p_assessment_id IS NOT NULL THEN
      RAISE EXCEPTION 'CV extraction requires a CV and no assessment'
        USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
      SELECT 1
        FROM public.cv_versions AS c
       WHERE c.id = p_cv_version_id
         AND c.application_id = p_application_id
    ) THEN
      RAISE EXCEPTION 'CV version does not belong to application'
        USING ERRCODE = '23503';
    END IF;
  ELSE
    IF p_assessment_id IS NULL OR p_cv_version_id IS NOT NULL THEN
      RAISE EXCEPTION 'Assessment processing requires an assessment and no independent CV'
        USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
      SELECT 1
        FROM public.assessments AS a
       WHERE a.id = p_assessment_id
         AND a.application_id = p_application_id
    ) THEN
      RAISE EXCEPTION 'Assessment does not belong to application'
        USING ERRCODE = '23503';
    END IF;
  END IF;

  v_available_at := COALESCE(p_available_at, pg_catalog.now());

  INSERT INTO public.processing_jobs (
    job_type,
    application_id,
    cv_version_id,
    assessment_id,
    priority,
    max_attempts,
    available_at,
    idempotency_key
  )
  VALUES (
    p_job_type,
    p_application_id,
    p_cv_version_id,
    p_assessment_id,
    COALESCE(p_priority, 0),
    p_max_attempts,
    v_available_at,
    v_key
  )
  ON CONFLICT (idempotency_key) DO NOTHING
  RETURNING * INTO v_job;

  IF FOUND THEN
    v_created := true;
  ELSE
    SELECT j.*
      INTO v_job
      FROM public.processing_jobs AS j
     WHERE j.idempotency_key = v_key
     FOR SHARE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Idempotency conflict could not be resolved'
        USING ERRCODE = '40001';
    END IF;

    IF v_job.job_type IS DISTINCT FROM p_job_type
       OR v_job.application_id IS DISTINCT FROM p_application_id
       OR v_job.cv_version_id IS DISTINCT FROM p_cv_version_id
       OR v_job.assessment_id IS DISTINCT FROM p_assessment_id THEN
      RAISE EXCEPTION 'Idempotency key is already used for another job'
        USING ERRCODE = '23505';
    END IF;
  END IF;

  RETURN QUERY
  SELECT v_job.id,
         v_created,
         v_job.status,
         v_job.job_type,
         v_job.application_id,
         v_job.cv_version_id,
         v_job.assessment_id,
         v_job.attempt_count,
         v_job.max_attempts,
         v_job.available_at,
         v_job.idempotency_key;
END;
$function$;

CREATE OR REPLACE FUNCTION public.recover_expired_processing_jobs(
  p_limit integer
)
RETURNS TABLE (
  job_id uuid,
  resulting_status text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_job_id uuid;
  v_result text;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'Recovery limit must be between 1 and 20'
      USING ERRCODE = '22023';
  END IF;

  FOR v_job_id IN
    SELECT j.id
      FROM public.processing_jobs AS j
     WHERE j.status = 'processing'
       AND j.lease_expires_at <= pg_catalog.clock_timestamp()
     ORDER BY j.lease_expires_at, j.id
     LIMIT p_limit
     FOR UPDATE SKIP LOCKED
  LOOP
    v_result := public.processing_jobs_recover_one(v_job_id);
    IF v_result IS NOT NULL THEN
      job_id := v_job_id;
      resulting_status := v_result;
      RETURN NEXT;
    END IF;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.claim_processing_jobs(
  p_worker_id text,
  p_batch_size integer,
  p_lease_seconds integer DEFAULT 300
)
RETURNS SETOF public.processing_jobs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_worker_id text;
  v_now timestamptz;
BEGIN
  v_worker_id := pg_catalog.btrim(p_worker_id);

  IF p_worker_id IS NULL
     OR v_worker_id = ''
     OR pg_catalog.char_length(v_worker_id) > 128 THEN
    RAISE EXCEPTION 'Worker ID must be 1 to 128 characters'
      USING ERRCODE = '22023';
  END IF;

  IF p_batch_size IS NULL OR p_batch_size NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'Claim batch size must be between 1 and 20'
      USING ERRCODE = '22023';
  END IF;

  IF p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 60 AND 900 THEN
    RAISE EXCEPTION 'Lease duration must be between 60 and 900 seconds'
      USING ERRCODE = '22023';
  END IF;

  PERFORM 1
    FROM public.recover_expired_processing_jobs(20);

  v_now := pg_catalog.clock_timestamp();

  RETURN QUERY
  WITH candidates AS (
    SELECT j.id
      FROM public.processing_jobs AS j
     WHERE j.status IN ('queued', 'retry_wait')
       AND j.available_at <= v_now
       AND j.attempt_count < j.max_attempts
     ORDER BY j.priority DESC, j.available_at, j.created_at, j.id
     LIMIT p_batch_size
     FOR UPDATE SKIP LOCKED
  )
  UPDATE public.processing_jobs AS j
     SET status = 'processing',
         attempt_count = j.attempt_count + 1,
         locked_at = v_now,
         locked_by = v_worker_id,
         lease_expires_at = v_now + pg_catalog.make_interval(secs => p_lease_seconds),
         claim_token = pg_catalog.gen_random_uuid()
    FROM candidates
   WHERE j.id = candidates.id
  RETURNING j.*;
END;
$function$;

CREATE OR REPLACE FUNCTION public.renew_processing_job_lease(
  p_job_id uuid,
  p_worker_id text,
  p_claim_token uuid,
  p_lease_seconds integer
)
RETURNS TABLE (
  job_id uuid,
  lease_expires_at timestamptz,
  claim_token uuid
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_worker_id text;
  v_now timestamptz;
BEGIN
  v_worker_id := pg_catalog.btrim(p_worker_id);

  IF p_worker_id IS NULL
     OR v_worker_id = ''
     OR pg_catalog.char_length(v_worker_id) > 128 THEN
    RAISE EXCEPTION 'Worker ID must be 1 to 128 characters'
      USING ERRCODE = '22023';
  END IF;

  IF p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 60 AND 900 THEN
    RAISE EXCEPTION 'Lease duration must be between 60 and 900 seconds'
      USING ERRCODE = '22023';
  END IF;

  PERFORM 1
    FROM public.processing_jobs AS j
   WHERE j.id = p_job_id
   FOR UPDATE;

  v_now := pg_catalog.clock_timestamp();

  UPDATE public.processing_jobs AS j
     SET lease_expires_at = v_now + pg_catalog.make_interval(secs => p_lease_seconds)
   WHERE j.id = p_job_id
     AND j.status = 'processing'
     AND j.locked_by = v_worker_id
     AND j.claim_token = p_claim_token
     AND j.lease_expires_at > v_now
  RETURNING j.id, j.lease_expires_at, j.claim_token
  INTO job_id, lease_expires_at, claim_token;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Processing lease is stale, expired, or not owned by worker'
      USING ERRCODE = '40001';
  END IF;

  RETURN NEXT;
END;
$function$;

CREATE OR REPLACE FUNCTION public.complete_processing_job(
  p_job_id uuid,
  p_worker_id text,
  p_claim_token uuid
)
RETURNS public.processing_jobs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_worker_id text;
  v_job public.processing_jobs%ROWTYPE;
  v_cv_status text;
  v_extracted_text text;
  v_assessment_status text;
  v_now timestamptz;
BEGIN
  v_worker_id := pg_catalog.btrim(p_worker_id);

  IF p_worker_id IS NULL
     OR v_worker_id = ''
     OR pg_catalog.char_length(v_worker_id) > 128 THEN
    RAISE EXCEPTION 'Worker ID must be 1 to 128 characters'
      USING ERRCODE = '22023';
  END IF;

  SELECT j.* INTO v_job
    FROM public.processing_jobs AS j
   WHERE j.id = p_job_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Processing job claim is stale or invalid'
      USING ERRCODE = '40001';
  END IF;

  v_now := pg_catalog.clock_timestamp();

  IF v_job.status <> 'processing'
     OR v_job.locked_by <> v_worker_id
     OR v_job.claim_token IS DISTINCT FROM p_claim_token
     OR v_job.lease_expires_at <= v_now THEN
    RAISE EXCEPTION 'Processing job claim is stale or invalid'
      USING ERRCODE = '40001';
  END IF;

  IF v_job.job_type = 'extract_cv' THEN
    SELECT c.extraction_status, c.extracted_text
      INTO v_cv_status, v_extracted_text
      FROM public.cv_versions AS c
     WHERE c.id = v_job.cv_version_id
     FOR SHARE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'CV version does not exist: %', v_job.cv_version_id
        USING ERRCODE = '23503';
    END IF;

    IF v_cv_status <> 'completed'
       OR v_extracted_text IS NULL
       OR v_extracted_text !~ '[^[:space:]]' THEN
      RAISE EXCEPTION 'CV extraction is not successfully persisted'
        USING ERRCODE = '55000';
    END IF;
  ELSE
    SELECT a.status
      INTO v_assessment_status
      FROM public.assessments AS a
     WHERE a.id = v_job.assessment_id
     FOR SHARE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Assessment does not exist: %', v_job.assessment_id
        USING ERRCODE = '23503';
    END IF;

    IF v_assessment_status <> 'completed' THEN
      RAISE EXCEPTION 'Assessment is not successfully persisted'
        USING ERRCODE = '55000';
    END IF;
  END IF;

  v_now := pg_catalog.clock_timestamp();

  UPDATE public.processing_jobs
     SET status = 'completed',
         completed_at = v_now,
         locked_at = NULL,
         locked_by = NULL,
         lease_expires_at = NULL,
         claim_token = NULL
   WHERE id = v_job.id
     AND status = 'processing'
     AND locked_by = v_worker_id
     AND claim_token = p_claim_token
     AND lease_expires_at > v_now
  RETURNING * INTO v_job;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Processing job claim was superseded'
      USING ERRCODE = '40001';
  END IF;

  RETURN v_job;
END;
$function$;

CREATE OR REPLACE FUNCTION public.retry_processing_job(
  p_job_id uuid,
  p_worker_id text,
  p_claim_token uuid,
  p_error_code text,
  p_error_summary text
)
RETURNS public.processing_jobs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_worker_id text;
  v_job public.processing_jobs%ROWTYPE;
  v_result_status text;
  v_cv_status text;
  v_extracted_text text;
  v_assessment_status text;
  v_now timestamptz;
BEGIN
  v_worker_id := pg_catalog.btrim(p_worker_id);

  IF p_worker_id IS NULL
     OR v_worker_id = ''
     OR pg_catalog.char_length(v_worker_id) > 128 THEN
    RAISE EXCEPTION 'Worker ID must be 1 to 128 characters'
      USING ERRCODE = '22023';
  END IF;

  IF p_error_code IS NULL
     OR pg_catalog.btrim(p_error_code) = ''
     OR pg_catalog.char_length(p_error_code) > 128
     OR p_error_summary IS NULL
     OR pg_catalog.btrim(p_error_summary) = ''
     OR pg_catalog.char_length(p_error_summary) > 500 THEN
    RAISE EXCEPTION 'Retry error fields are invalid'
      USING ERRCODE = '22023';
  END IF;

  SELECT j.* INTO v_job
    FROM public.processing_jobs AS j
   WHERE j.id = p_job_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Processing job claim is stale or invalid'
      USING ERRCODE = '40001';
  END IF;

  v_now := pg_catalog.clock_timestamp();

  IF v_job.status <> 'processing'
     OR v_job.locked_by <> v_worker_id
     OR v_job.claim_token IS DISTINCT FROM p_claim_token
     OR v_job.lease_expires_at <= v_now THEN
    RAISE EXCEPTION 'Processing job claim is stale or invalid'
      USING ERRCODE = '40001';
  END IF;

  -- Reconcile a result that was persisted before the worker reported a
  -- retry. This makes persisted entity state authoritative and prevents a
  -- successful result from being needlessly claimed again.
  IF v_job.job_type = 'extract_cv' THEN
    SELECT c.extraction_status, c.extracted_text
      INTO v_cv_status, v_extracted_text
      FROM public.cv_versions AS c
     WHERE c.id = v_job.cv_version_id
     FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'CV version does not exist: %', v_job.cv_version_id
        USING ERRCODE = '23503';
    END IF;

    IF v_cv_status = 'completed'
       AND v_extracted_text IS NOT NULL
       AND v_extracted_text ~ '[^[:space:]]' THEN
      v_result_status := 'completed';
    ELSIF v_cv_status IN ('needs_manual_review', 'failed') THEN
      v_result_status := v_cv_status;
    END IF;
  ELSE
    SELECT a.status
      INTO v_assessment_status
      FROM public.assessments AS a
     WHERE a.id = v_job.assessment_id
     FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Assessment does not exist: %', v_job.assessment_id
        USING ERRCODE = '23503';
    END IF;

    IF v_assessment_status IN ('completed', 'needs_manual_review', 'failed') THEN
      v_result_status := CASE
        WHEN v_assessment_status = 'completed' THEN 'completed'
        ELSE v_assessment_status
      END;
    END IF;
  END IF;

  IF v_result_status IS NOT NULL THEN
    v_now := pg_catalog.clock_timestamp();

    UPDATE public.processing_jobs
       SET status = v_result_status,
           completed_at = CASE WHEN v_result_status = 'completed' THEN v_now ELSE NULL END,
           last_error_code = CASE WHEN v_result_status = 'completed' THEN last_error_code ELSE pg_catalog.btrim(p_error_code) END,
           last_error_summary = CASE WHEN v_result_status = 'completed' THEN last_error_summary ELSE pg_catalog.btrim(p_error_summary) END,
           locked_at = NULL,
           locked_by = NULL,
           lease_expires_at = NULL,
           claim_token = NULL
     WHERE id = v_job.id
       AND status = 'processing'
       AND locked_by = v_worker_id
       AND claim_token = p_claim_token
       AND lease_expires_at > v_now
    RETURNING * INTO v_job;
  ELSIF v_job.attempt_count < v_job.max_attempts THEN
    v_now := pg_catalog.clock_timestamp();

    UPDATE public.processing_jobs
       SET status = 'retry_wait',
           available_at = v_now + public.processing_jobs_retry_delay(v_job.attempt_count),
           last_error_code = pg_catalog.btrim(p_error_code),
           last_error_summary = pg_catalog.btrim(p_error_summary),
           locked_at = NULL,
           locked_by = NULL,
           lease_expires_at = NULL,
           claim_token = NULL
     WHERE id = v_job.id
       AND status = 'processing'
       AND locked_by = v_worker_id
       AND claim_token = p_claim_token
       AND lease_expires_at > v_now
    RETURNING * INTO v_job;
  ELSE
    v_result_status := public.processing_jobs_reconcile_entity_terminal(
      v_job.id,
      'needs_manual_review',
      pg_catalog.btrim(p_error_code),
      pg_catalog.btrim(p_error_summary)
    );

    v_now := pg_catalog.clock_timestamp();

    UPDATE public.processing_jobs
       SET status = v_result_status,
           completed_at = CASE WHEN v_result_status = 'completed' THEN v_now ELSE NULL END,
           last_error_code = CASE WHEN v_result_status = 'completed' THEN last_error_code ELSE pg_catalog.btrim(p_error_code) END,
           last_error_summary = CASE WHEN v_result_status = 'completed' THEN last_error_summary ELSE pg_catalog.btrim(p_error_summary) END,
           locked_at = NULL,
           locked_by = NULL,
           lease_expires_at = NULL,
           claim_token = NULL
     WHERE id = v_job.id
       AND status = 'processing'
       AND locked_by = v_worker_id
       AND claim_token = p_claim_token
       AND lease_expires_at > v_now
    RETURNING * INTO v_job;
  END IF;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Processing job claim was superseded'
      USING ERRCODE = '40001';
  END IF;

  RETURN v_job;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fail_processing_job(
  p_job_id uuid,
  p_worker_id text,
  p_claim_token uuid,
  p_failure_kind text,
  p_error_code text,
  p_error_summary text
)
RETURNS public.processing_jobs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_worker_id text;
  v_job public.processing_jobs%ROWTYPE;
  v_target text;
  v_result_status text;
  v_now timestamptz;
BEGIN
  v_worker_id := pg_catalog.btrim(p_worker_id);

  IF p_worker_id IS NULL
     OR v_worker_id = ''
     OR pg_catalog.char_length(v_worker_id) > 128 THEN
    RAISE EXCEPTION 'Worker ID must be 1 to 128 characters'
      USING ERRCODE = '22023';
  END IF;

  IF p_failure_kind IS NULL
     OR p_failure_kind NOT IN ('permanent', 'needs_manual_review') THEN
    RAISE EXCEPTION 'Unsupported processing failure kind: %', p_failure_kind
      USING ERRCODE = '22023';
  END IF;

  IF p_error_code IS NULL
     OR pg_catalog.btrim(p_error_code) = ''
     OR pg_catalog.char_length(p_error_code) > 128
     OR p_error_summary IS NULL
     OR pg_catalog.btrim(p_error_summary) = ''
     OR pg_catalog.char_length(p_error_summary) > 500 THEN
    RAISE EXCEPTION 'Failure error fields are invalid'
      USING ERRCODE = '22023';
  END IF;

  SELECT j.* INTO v_job
    FROM public.processing_jobs AS j
   WHERE j.id = p_job_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Processing job claim is stale or invalid'
      USING ERRCODE = '40001';
  END IF;

  v_now := pg_catalog.clock_timestamp();

  IF v_job.status <> 'processing'
     OR v_job.locked_by <> v_worker_id
     OR v_job.claim_token IS DISTINCT FROM p_claim_token
     OR v_job.lease_expires_at <= v_now THEN
    RAISE EXCEPTION 'Processing job claim is stale or invalid'
      USING ERRCODE = '40001';
  END IF;

  v_target := CASE
    WHEN p_failure_kind = 'permanent' THEN 'failed'
    ELSE 'needs_manual_review'
  END;

  v_result_status := public.processing_jobs_reconcile_entity_terminal(
    v_job.id,
    v_target,
    pg_catalog.btrim(p_error_code),
    pg_catalog.btrim(p_error_summary)
  );

  v_now := pg_catalog.clock_timestamp();

  UPDATE public.processing_jobs
     SET status = v_result_status,
         completed_at = CASE WHEN v_result_status = 'completed' THEN v_now ELSE NULL END,
         last_error_code = CASE WHEN v_result_status = 'completed' THEN last_error_code ELSE pg_catalog.btrim(p_error_code) END,
         last_error_summary = CASE WHEN v_result_status = 'completed' THEN last_error_summary ELSE pg_catalog.btrim(p_error_summary) END,
         locked_at = NULL,
         locked_by = NULL,
         lease_expires_at = NULL,
         claim_token = NULL
   WHERE id = v_job.id
     AND status = 'processing'
     AND locked_by = v_worker_id
     AND claim_token = p_claim_token
     AND lease_expires_at > v_now
  RETURNING * INTO v_job;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Processing job claim was superseded'
      USING ERRCODE = '40001';
  END IF;

  RETURN v_job;
END;
$function$;

-- Queue tables are accessed through trusted operations only.
REVOKE ALL ON TABLE public.processing_jobs FROM PUBLIC;
REVOKE ALL ON TABLE public.processing_jobs FROM anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.processing_jobs_retry_delay(integer)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.processing_jobs_reconcile_entity_terminal(
  uuid, text, text, text
)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.processing_jobs_recover_one(uuid)
  FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.enqueue_processing_job(
  text, uuid, uuid, uuid, integer, integer, timestamptz, text
)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.enqueue_processing_job(
  text, uuid, uuid, uuid, integer, integer, timestamptz, text
)
  TO service_role;

REVOKE ALL ON FUNCTION public.recover_expired_processing_jobs(integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.recover_expired_processing_jobs(integer)
  TO service_role;

REVOKE ALL ON FUNCTION public.claim_processing_jobs(text, integer, integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.claim_processing_jobs(text, integer, integer)
  TO service_role;

REVOKE ALL ON FUNCTION public.renew_processing_job_lease(uuid, text, uuid, integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.renew_processing_job_lease(uuid, text, uuid, integer)
  TO service_role;

REVOKE ALL ON FUNCTION public.complete_processing_job(uuid, text, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.complete_processing_job(uuid, text, uuid)
  TO service_role;

REVOKE ALL ON FUNCTION public.retry_processing_job(uuid, text, uuid, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.retry_processing_job(uuid, text, uuid, text, text)
  TO service_role;

REVOKE ALL ON FUNCTION public.fail_processing_job(uuid, text, uuid, text, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fail_processing_job(uuid, text, uuid, text, text, text)
  TO service_role;
