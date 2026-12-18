-- XK Recruiter Dashboard
-- Migration 0010: durable email tasks and dispatch intents
--
-- Email work is mediated by the trusted application server. Browser clients
-- and n8n receive no direct table access or privileged RPC credentials.

CREATE TABLE public.email_tasks (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  agency_id uuid NOT NULL,
  application_id uuid,
  idempotency_key text NOT NULL,
  recipient_email text NOT NULL,
  template_key text NOT NULL,
  template_version text NOT NULL,
  subject text NOT NULL,
  rendered_payload jsonb NOT NULL,
  status text NOT NULL,
  failure_class text,
  requires_approval boolean NOT NULL DEFAULT false,
  created_by_profile_id uuid,
  approved_by uuid,
  approved_at timestamptz,
  cancelled_by uuid,
  cancelled_at timestamptz,
  cancellation_reason text,
  provider text NOT NULL DEFAULT 'gmail',
  provider_message_id text,
  attempt_count integer NOT NULL DEFAULT 0,
  max_attempts integer NOT NULL DEFAULT 5,
  next_attempt_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  last_error_code text,
  last_error text,
  worker_id text,
  claim_token uuid,
  claimed_at timestamptz,
  lease_expires_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT email_tasks_pkey PRIMARY KEY (id),
  CONSTRAINT email_tasks_agency_fkey
    FOREIGN KEY (agency_id)
    REFERENCES public.agency_settings (id)
    ON DELETE RESTRICT,
  CONSTRAINT email_tasks_application_fkey
    FOREIGN KEY (application_id)
    REFERENCES public.applications (id)
    ON DELETE RESTRICT,
  CONSTRAINT email_tasks_created_by_profile_fkey
    FOREIGN KEY (created_by_profile_id)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT email_tasks_approved_by_fkey
    FOREIGN KEY (approved_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT email_tasks_cancelled_by_fkey
    FOREIGN KEY (cancelled_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT email_tasks_idempotency_key_check
    CHECK (pg_catalog.btrim(idempotency_key) <> ''),
  CONSTRAINT email_tasks_recipient_email_check
    CHECK (pg_catalog.btrim(recipient_email) <> ''),
  CONSTRAINT email_tasks_template_key_check
    CHECK (pg_catalog.btrim(template_key) <> ''),
  CONSTRAINT email_tasks_template_version_check
    CHECK (pg_catalog.btrim(template_version) <> ''),
  CONSTRAINT email_tasks_subject_check
    CHECK (pg_catalog.btrim(subject) <> ''),
  CONSTRAINT email_tasks_payload_check
    CHECK (pg_catalog.jsonb_typeof(rendered_payload) = 'object'),
  CONSTRAINT email_tasks_status_check
    CHECK (status IN ('queued', 'processing', 'sent', 'failed', 'awaiting_approval', 'cancelled')),
  CONSTRAINT email_tasks_failure_class_check
    CHECK (failure_class IS NULL OR failure_class IN ('transient', 'permanent', 'uncertain', 'held')),
  CONSTRAINT email_tasks_status_failure_check
    CHECK (
      (status = 'failed' AND failure_class IS NOT NULL)
      OR (status <> 'failed' AND failure_class IS NULL)
    ),
  CONSTRAINT email_tasks_approval_check
    CHECK (
      (approved_by IS NULL AND approved_at IS NULL)
      OR (approved_by IS NOT NULL AND approved_at IS NOT NULL)
    ),
  CONSTRAINT email_tasks_approval_status_check
    CHECK (status <> 'awaiting_approval' OR requires_approval),
  CONSTRAINT email_tasks_cancellation_check
    CHECK (
      (cancelled_by IS NULL AND cancelled_at IS NULL AND cancellation_reason IS NULL)
      OR (
        cancelled_by IS NOT NULL
        AND cancelled_at IS NOT NULL
        AND cancellation_reason IS NOT NULL
        AND pg_catalog.btrim(cancellation_reason) <> ''
      )
    ),
  CONSTRAINT email_tasks_provider_check
    CHECK (provider = 'gmail'),
  CONSTRAINT email_tasks_attempt_count_check
    CHECK (attempt_count BETWEEN 0 AND max_attempts),
  CONSTRAINT email_tasks_max_attempts_check
    CHECK (max_attempts = 5),
  CONSTRAINT email_tasks_approved_status_check
    CHECK (
      requires_approval = false
      OR status = 'awaiting_approval'
      OR status IN ('failed', 'cancelled')
      OR (
        status IN ('queued', 'processing', 'sent')
        AND approved_by IS NOT NULL
        AND approved_at IS NOT NULL
      )
    ),
  CONSTRAINT email_tasks_lease_check
    CHECK (
      (worker_id IS NULL AND claim_token IS NULL AND claimed_at IS NULL AND lease_expires_at IS NULL)
      OR (
        worker_id IS NOT NULL
        AND claim_token IS NOT NULL
        AND claimed_at IS NOT NULL
        AND lease_expires_at IS NOT NULL
        AND lease_expires_at >= claimed_at
      )
    )
);

CREATE TABLE public.email_dispatch_intents (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  email_task_id uuid NOT NULL,
  dispatch_attempt_number integer NOT NULL,
  email_idempotency_key text NOT NULL,
  attempt_idempotency_key text NOT NULL,
  status text NOT NULL,
  claim_token uuid NOT NULL,
  provider text NOT NULL DEFAULT 'gmail',
  provider_message_id text,
  requested_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  submitted_at timestamptz,
  outcome_at timestamptz,
  error_code text,
  error_summary text,
  reconciliation_metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT email_dispatch_intents_pkey PRIMARY KEY (id),
  CONSTRAINT email_dispatch_intents_task_fkey
    FOREIGN KEY (email_task_id)
    REFERENCES public.email_tasks (id)
    ON DELETE RESTRICT,
  CONSTRAINT email_dispatch_intents_attempt_number_check
    CHECK (dispatch_attempt_number >= 1),
  CONSTRAINT email_dispatch_intents_email_key_check
    CHECK (pg_catalog.btrim(email_idempotency_key) <> ''),
  CONSTRAINT email_dispatch_intents_attempt_key_check
    CHECK (pg_catalog.btrim(attempt_idempotency_key) <> ''),
  CONSTRAINT email_dispatch_intents_status_check
    CHECK (status IN ('created', 'submitted', 'confirmed_sent', 'confirmed_not_sent', 'uncertain', 'held')),
  CONSTRAINT email_dispatch_intents_provider_check
    CHECK (provider = 'gmail'),
  CONSTRAINT email_dispatch_intents_metadata_check
    CHECK (pg_catalog.jsonb_typeof(reconciliation_metadata) = 'object'),
  CONSTRAINT email_dispatch_intents_terminal_time_check
    CHECK (
      status IN ('created', 'submitted')
      OR outcome_at IS NOT NULL
    ),
  CONSTRAINT email_dispatch_intents_submitted_time_check
    CHECK (status <> 'submitted' OR submitted_at IS NOT NULL)
);

CREATE UNIQUE INDEX email_tasks_idempotency_key_uq
  ON public.email_tasks (idempotency_key);

CREATE INDEX email_tasks_claimable_idx
  ON public.email_tasks (next_attempt_at, id)
  WHERE (
    status = 'queued'
    OR (status = 'failed' AND failure_class = 'transient')
  );

CREATE INDEX email_tasks_expired_lease_idx
  ON public.email_tasks (lease_expires_at, id)
  WHERE lease_expires_at IS NOT NULL;

CREATE INDEX email_tasks_agency_status_created_idx
  ON public.email_tasks (agency_id, status, created_at DESC);

CREATE INDEX email_tasks_application_created_idx
  ON public.email_tasks (application_id, created_at DESC)
  WHERE application_id IS NOT NULL;

CREATE UNIQUE INDEX email_dispatch_intents_task_attempt_uq
  ON public.email_dispatch_intents (email_task_id, dispatch_attempt_number);

CREATE UNIQUE INDEX email_dispatch_intents_attempt_idempotency_key_uq
  ON public.email_dispatch_intents (attempt_idempotency_key);

CREATE UNIQUE INDEX email_dispatch_intents_active_task_uq
  ON public.email_dispatch_intents (email_task_id)
  WHERE status IN ('created', 'submitted', 'uncertain', 'held');

CREATE INDEX email_dispatch_intents_task_created_idx
  ON public.email_dispatch_intents (email_task_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.email_dispatch_intents_validate_parent()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_task_key text;
BEGIN
  SELECT idempotency_key
    INTO v_task_key
    FROM public.email_tasks
   WHERE id = NEW.email_task_id
   FOR SHARE;

  IF NOT FOUND OR v_task_key IS DISTINCT FROM NEW.email_idempotency_key THEN
    RAISE EXCEPTION 'Dispatch intent logical identity does not match its parent task'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.email_dispatch_intents_guard_identity()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Email dispatch intents are append-only: %', OLD.id
      USING ERRCODE = '55000';
  END IF;

  IF OLD.email_task_id IS DISTINCT FROM NEW.email_task_id
     OR OLD.dispatch_attempt_number IS DISTINCT FROM NEW.dispatch_attempt_number
     OR OLD.email_idempotency_key IS DISTINCT FROM NEW.email_idempotency_key
     OR OLD.attempt_idempotency_key IS DISTINCT FROM NEW.attempt_idempotency_key
     OR OLD.claim_token IS DISTINCT FROM NEW.claim_token
     OR OLD.provider IS DISTINCT FROM NEW.provider
     OR OLD.requested_at IS DISTINCT FROM NEW.requested_at
     OR OLD.created_at IS DISTINCT FROM NEW.created_at THEN
    RAISE EXCEPTION 'Email dispatch intent identity is immutable: %', OLD.id
      USING ERRCODE = '55000';
  END IF;

  IF OLD.status IS DISTINCT FROM NEW.status
     AND NOT (
       (OLD.status = 'created' AND NEW.status IN ('submitted', 'confirmed_sent', 'confirmed_not_sent', 'uncertain', 'held'))
       OR (OLD.status = 'submitted' AND NEW.status IN ('confirmed_sent', 'confirmed_not_sent', 'uncertain', 'held'))
       OR (OLD.status = 'held' AND NEW.status IN ('confirmed_sent', 'confirmed_not_sent'))
       OR (OLD.status = 'uncertain' AND NEW.status IN ('confirmed_sent', 'confirmed_not_sent'))
     ) THEN
    RAISE EXCEPTION 'Invalid email dispatch intent state transition: % to %', OLD.status, NEW.status
      USING ERRCODE = '55000';
  END IF;

  RETURN NEW;
END;
$function$;

CREATE TRIGGER email_tasks_set_updated_at
  BEFORE UPDATE ON public.email_tasks
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER email_dispatch_intents_set_updated_at
  BEFORE UPDATE ON public.email_dispatch_intents
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER email_dispatch_intents_validate_parent
  BEFORE INSERT OR UPDATE ON public.email_dispatch_intents
  FOR EACH ROW
  EXECUTE FUNCTION public.email_dispatch_intents_validate_parent();

CREATE TRIGGER email_dispatch_intents_guard_update
  BEFORE UPDATE ON public.email_dispatch_intents
  FOR EACH ROW
  EXECUTE FUNCTION public.email_dispatch_intents_guard_identity();

CREATE TRIGGER email_dispatch_intents_guard_delete
  BEFORE DELETE ON public.email_dispatch_intents
  FOR EACH ROW
  EXECUTE FUNCTION public.email_dispatch_intents_guard_identity();

CREATE OR REPLACE FUNCTION public.create_email_task(
  p_agency_id uuid,
  p_application_id uuid,
  p_idempotency_key text,
  p_recipient_email text,
  p_template_key text,
  p_template_version text,
  p_subject text,
  p_rendered_payload jsonb,
  p_requires_approval boolean,
  p_created_by_profile_id uuid,
  p_provider text DEFAULT 'gmail'
)
RETURNS public.email_tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_task public.email_tasks%ROWTYPE;
  v_agency_id uuid;
  v_profile public.profiles%ROWTYPE;
BEGIN
  SELECT id INTO v_agency_id
    FROM public.agency_settings
   WHERE singleton_key = 'agency'
   FOR SHARE;

  IF NOT FOUND OR v_agency_id IS DISTINCT FROM p_agency_id THEN
    RAISE EXCEPTION 'Invalid agency ownership' USING ERRCODE = '42501';
  END IF;

  IF p_application_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.applications WHERE id = p_application_id) THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id USING ERRCODE = '23503';
  END IF;

  IF p_created_by_profile_id IS NOT NULL THEN
    SELECT * INTO v_profile
      FROM public.profiles
     WHERE id = p_created_by_profile_id
     FOR SHARE;
    IF NOT FOUND OR NOT v_profile.is_active OR v_profile.role NOT IN ('admin', 'recruiter') THEN
      RAISE EXCEPTION 'Creating profile is not authorized' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF p_provider IS DISTINCT FROM 'gmail' THEN
    RAISE EXCEPTION 'Unsupported email provider: %', p_provider USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.email_tasks (
    agency_id, application_id, idempotency_key, recipient_email,
    template_key, template_version, subject, rendered_payload,
    status, requires_approval, created_by_profile_id, provider
  )
  VALUES (
    p_agency_id, p_application_id, p_idempotency_key, p_recipient_email,
    p_template_key, p_template_version, p_subject, p_rendered_payload,
    CASE WHEN p_requires_approval THEN 'awaiting_approval' ELSE 'queued' END,
    p_requires_approval, p_created_by_profile_id, p_provider
  )
  ON CONFLICT (idempotency_key) DO NOTHING
  RETURNING * INTO v_task;

  IF NOT FOUND THEN
    SELECT * INTO v_task
      FROM public.email_tasks
     WHERE idempotency_key = p_idempotency_key
     FOR SHARE;
    IF NOT FOUND
       OR v_task.agency_id IS DISTINCT FROM p_agency_id
       OR v_task.application_id IS DISTINCT FROM p_application_id
       OR v_task.recipient_email IS DISTINCT FROM p_recipient_email
       OR v_task.template_key IS DISTINCT FROM p_template_key
       OR v_task.template_version IS DISTINCT FROM p_template_version
       OR v_task.subject IS DISTINCT FROM p_subject
       OR v_task.rendered_payload IS DISTINCT FROM p_rendered_payload
       OR v_task.requires_approval IS DISTINCT FROM p_requires_approval
       OR v_task.provider IS DISTINCT FROM p_provider THEN
      RAISE EXCEPTION 'Logical email idempotency key conflicts with another task'
        USING ERRCODE = '23505';
    END IF;
  END IF;

  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.approve_email_task(
  p_task_id uuid,
  p_authenticated_actor_id uuid,
  p_subject text,
  p_rendered_payload jsonb
)
RETURNS public.email_tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_task public.email_tasks%ROWTYPE;
  v_profile public.profiles%ROWTYPE;
  v_agency_id uuid;
BEGIN
  SELECT * INTO v_profile FROM public.profiles
   WHERE id = p_authenticated_actor_id FOR SHARE;
  IF NOT FOUND OR NOT v_profile.is_active OR v_profile.role NOT IN ('admin', 'recruiter') THEN
    RAISE EXCEPTION 'Approval actor is not authorized' USING ERRCODE = '42501';
  END IF;

  SELECT id INTO v_agency_id FROM public.agency_settings
   WHERE singleton_key = 'agency' FOR SHARE;
  SELECT * INTO v_task FROM public.email_tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.agency_id IS DISTINCT FROM v_agency_id THEN
    RAISE EXCEPTION 'Email task does not belong to the agency' USING ERRCODE = '42501';
  END IF;
  IF v_task.status <> 'awaiting_approval' OR NOT v_task.requires_approval THEN
    RAISE EXCEPTION 'Email task is not awaiting approval' USING ERRCODE = '55000';
  END IF;
  IF p_rendered_payload IS NULL OR pg_catalog.jsonb_typeof(p_rendered_payload) <> 'object'
     OR p_subject IS NULL OR pg_catalog.btrim(p_subject) = '' THEN
    RAISE EXCEPTION 'Approved email content is invalid' USING ERRCODE = '22023';
  END IF;

  UPDATE public.email_tasks
     SET subject = p_subject,
         rendered_payload = p_rendered_payload,
         approved_by = p_authenticated_actor_id,
         approved_at = pg_catalog.now(),
         status = 'queued',
         failure_class = NULL,
         next_attempt_at = pg_catalog.now()
   WHERE id = p_task_id
  RETURNING * INTO v_task;
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_email_task(
  p_task_id uuid,
  p_authenticated_actor_id uuid,
  p_reason text
)
RETURNS public.email_tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_task public.email_tasks%ROWTYPE;
  v_profile public.profiles%ROWTYPE;
  v_agency_id uuid;
BEGIN
  SELECT * INTO v_profile FROM public.profiles
   WHERE id = p_authenticated_actor_id FOR SHARE;
  IF NOT FOUND OR NOT v_profile.is_active OR v_profile.role NOT IN ('admin', 'recruiter') THEN
    RAISE EXCEPTION 'Cancellation actor is not authorized' USING ERRCODE = '42501';
  END IF;
  IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' THEN
    RAISE EXCEPTION 'Cancellation reason is required' USING ERRCODE = '22023';
  END IF;
  SELECT id INTO v_agency_id FROM public.agency_settings WHERE singleton_key = 'agency' FOR SHARE;
  SELECT * INTO v_task FROM public.email_tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.agency_id IS DISTINCT FROM v_agency_id THEN
    RAISE EXCEPTION 'Email task does not belong to the agency' USING ERRCODE = '42501';
  END IF;
  IF v_task.status IN ('sent', 'cancelled') THEN
    RAISE EXCEPTION 'Email task cannot be cancelled in its current state' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.email_dispatch_intents
     WHERE email_task_id = p_task_id
       AND status IN ('created', 'submitted', 'uncertain', 'held')
  ) THEN
    RAISE EXCEPTION 'Email task has an active or unresolved dispatch intent' USING ERRCODE = '55000';
  END IF;

  UPDATE public.email_tasks
     SET status = 'cancelled', failure_class = NULL,
         cancelled_by = p_authenticated_actor_id,
         cancelled_at = pg_catalog.now(), cancellation_reason = p_reason,
         worker_id = NULL, claim_token = NULL, claimed_at = NULL, lease_expires_at = NULL
   WHERE id = p_task_id
  RETURNING * INTO v_task;
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.claim_email_tasks(
  p_worker_id text,
  p_batch_size integer,
  p_lease_seconds integer
)
RETURNS SETOF public.email_tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_task public.email_tasks%ROWTYPE;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_token uuid;
BEGIN
  IF p_worker_id IS NULL OR pg_catalog.btrim(p_worker_id) = ''
     OR p_batch_size IS NULL
     OR p_lease_seconds IS NULL
     OR p_batch_size NOT BETWEEN 1 AND 100
     OR p_lease_seconds NOT BETWEEN 30 AND 3600 THEN
    RAISE EXCEPTION 'Invalid worker claim arguments' USING ERRCODE = '22023';
  END IF;

  UPDATE public.email_tasks AS t
     SET status = CASE WHEN t.failure_class = 'transient' THEN 'failed' ELSE 'queued' END,
         worker_id = NULL, claim_token = NULL, claimed_at = NULL, lease_expires_at = NULL
   WHERE t.status = 'processing'
     AND t.lease_expires_at < v_now
     AND NOT EXISTS (
       SELECT 1 FROM public.email_dispatch_intents i
        WHERE i.email_task_id = t.id
          AND i.status IN ('created', 'submitted', 'uncertain', 'held')
     );

  FOR v_task IN
    SELECT t.*
      FROM public.email_tasks t
     WHERE (
       t.status = 'queued'
       OR (
         t.status = 'failed'
         AND t.failure_class = 'transient'
         AND t.attempt_count < t.max_attempts
       )
     )
       AND t.next_attempt_at <= v_now
       AND (t.requires_approval = false OR t.approved_at IS NOT NULL)
       AND NOT EXISTS (
         SELECT 1 FROM public.email_dispatch_intents i
          WHERE i.email_task_id = t.id
            AND i.status IN ('created', 'submitted', 'uncertain', 'held')
       )
     ORDER BY t.next_attempt_at, t.id
     LIMIT p_batch_size
     FOR UPDATE SKIP LOCKED
  LOOP
    v_token := pg_catalog.gen_random_uuid();
    UPDATE public.email_tasks
       SET status = 'processing', failure_class = NULL, worker_id = p_worker_id,
           claim_token = v_token, claimed_at = v_now,
           lease_expires_at = v_now + pg_catalog.make_interval(secs => p_lease_seconds)
     WHERE id = v_task.id
    RETURNING * INTO v_task;
    RETURN NEXT v_task;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.renew_email_task_lease(
  p_task_id uuid, p_worker_id text, p_claim_token uuid, p_lease_seconds integer
)
RETURNS public.email_tasks
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_task public.email_tasks%ROWTYPE; v_now timestamptz := pg_catalog.clock_timestamp();
BEGIN
  IF p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 30 AND 3600 THEN RAISE EXCEPTION 'Invalid lease duration' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_task FROM public.email_tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.status <> 'processing' OR v_task.worker_id IS DISTINCT FROM p_worker_id
     OR v_task.claim_token IS DISTINCT FROM p_claim_token OR v_task.lease_expires_at <= v_now THEN
    RAISE EXCEPTION 'Email task lease is invalid or expired' USING ERRCODE = '42501';
  END IF;
  IF v_task.cancelled_at IS NOT NULL
     OR (v_task.requires_approval AND (v_task.approved_by IS NULL OR v_task.approved_at IS NULL)) THEN
    RAISE EXCEPTION 'Email task is not approved and dispatchable' USING ERRCODE = '55000';
  END IF;
  UPDATE public.email_tasks SET lease_expires_at = v_now + pg_catalog.make_interval(secs => p_lease_seconds)
   WHERE id = p_task_id RETURNING * INTO v_task;
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_email_dispatch_intent(
  p_task_id uuid, p_worker_id text, p_claim_token uuid, p_attempt_idempotency_key text
)
RETURNS public.email_dispatch_intents
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_task public.email_tasks%ROWTYPE;
  v_intent public.email_dispatch_intents%ROWTYPE;
  v_now timestamptz := pg_catalog.clock_timestamp();
BEGIN
  SELECT * INTO v_task FROM public.email_tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.status <> 'processing' OR v_task.worker_id IS DISTINCT FROM p_worker_id
     OR v_task.claim_token IS DISTINCT FROM p_claim_token OR v_task.lease_expires_at <= v_now THEN
    RAISE EXCEPTION 'Email task lease is invalid or expired' USING ERRCODE = '42501';
  END IF;
  IF v_task.cancelled_at IS NOT NULL
     OR (v_task.requires_approval AND (v_task.approved_by IS NULL OR v_task.approved_at IS NULL)) THEN
    RAISE EXCEPTION 'Email task is not approved and dispatchable' USING ERRCODE = '55000';
  END IF;
  SELECT * INTO v_intent FROM public.email_dispatch_intents
   WHERE attempt_idempotency_key = p_attempt_idempotency_key FOR SHARE;
  IF FOUND THEN
    IF v_intent.email_task_id IS DISTINCT FROM p_task_id
       OR v_intent.claim_token IS DISTINCT FROM p_claim_token THEN
      RAISE EXCEPTION 'Attempt idempotency key belongs to another task or claim'
        USING ERRCODE = '23505';
    END IF;
    RETURN v_intent;
  END IF;
  IF v_task.attempt_count >= v_task.max_attempts THEN
    RAISE EXCEPTION 'Email task has exhausted its attempt limit' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.email_dispatch_intents
     WHERE email_task_id = p_task_id
       AND status IN ('created', 'submitted', 'uncertain', 'held')
  ) THEN
    RAISE EXCEPTION 'Email task already has an active or unresolved dispatch intent'
      USING ERRCODE = '55000';
  END IF;
  INSERT INTO public.email_dispatch_intents (
    email_task_id, dispatch_attempt_number, email_idempotency_key,
    attempt_idempotency_key, status, claim_token, provider
  )
  VALUES (
    p_task_id, v_task.attempt_count + 1, v_task.idempotency_key,
    p_attempt_idempotency_key, 'created', p_claim_token, v_task.provider
  )
  RETURNING * INTO v_intent;

  UPDATE public.email_tasks SET attempt_count = attempt_count + 1 WHERE id = p_task_id;
  RETURN v_intent;
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_email_dispatch_outcome(
  p_intent_id uuid,
  p_task_id uuid,
  p_worker_id text,
  p_claim_token uuid,
  p_outcome text,
  p_provider_message_id text DEFAULT NULL,
  p_error_code text DEFAULT NULL,
  p_error_summary text DEFAULT NULL
)
RETURNS public.email_dispatch_intents
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_intent public.email_dispatch_intents%ROWTYPE;
  v_task public.email_tasks%ROWTYPE;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_failure_class text;
  v_next_attempt timestamptz;
  v_error_code text;
  v_error_summary text;
BEGIN
  SELECT * INTO v_task FROM public.email_tasks WHERE id = p_task_id FOR UPDATE;
  SELECT * INTO v_intent FROM public.email_dispatch_intents WHERE id = p_intent_id FOR UPDATE;
  IF NOT FOUND OR v_intent.email_task_id IS DISTINCT FROM p_task_id
     OR v_task.status <> 'processing' OR v_task.worker_id IS DISTINCT FROM p_worker_id
     OR v_task.claim_token IS DISTINCT FROM p_claim_token
     OR v_intent.claim_token IS DISTINCT FROM p_claim_token
     OR v_task.lease_expires_at <= v_now THEN
    RAISE EXCEPTION 'Email outcome authorization is invalid or expired' USING ERRCODE = '42501';
  END IF;
  IF p_outcome IS NULL
     OR p_outcome NOT IN ('submitted', 'confirmed_sent', 'confirmed_not_sent', 'confirmed_transient_failure', 'confirmed_permanent_failure', 'uncertain') THEN
    RAISE EXCEPTION 'Unsupported email provider outcome' USING ERRCODE = '22023';
  END IF;
  IF p_outcome = 'submitted' THEN
    IF v_intent.status <> 'created' THEN
      RAISE EXCEPTION 'Only a created email intent may be marked submitted' USING ERRCODE = '55000';
    END IF;
    UPDATE public.email_dispatch_intents
       SET status = 'submitted', submitted_at = v_now
     WHERE id = p_intent_id
    RETURNING * INTO v_intent;
    RETURN v_intent;
  END IF;
  IF v_intent.status NOT IN ('created', 'submitted') THEN
    RAISE EXCEPTION 'Email intent is no longer awaiting an outcome' USING ERRCODE = '55000';
  END IF;

  IF p_outcome = 'confirmed_sent' THEN
    UPDATE public.email_dispatch_intents
       SET status = 'confirmed_sent', provider_message_id = p_provider_message_id,
           submitted_at = COALESCE(submitted_at, v_now), outcome_at = v_now
     WHERE id = p_intent_id RETURNING * INTO v_intent;
    UPDATE public.email_tasks
       SET status = 'sent', failure_class = NULL, provider_message_id = p_provider_message_id,
           worker_id = NULL, claim_token = NULL, claimed_at = NULL, lease_expires_at = NULL
     WHERE id = p_task_id;
  ELSE
    v_failure_class := CASE
      WHEN p_outcome IN ('confirmed_not_sent', 'confirmed_transient_failure')
           AND v_task.attempt_count < v_task.max_attempts THEN 'transient'
      ELSE 'permanent'
    END;
    v_error_code := COALESCE(
      p_error_code,
      CASE p_outcome
        WHEN 'confirmed_not_sent' THEN 'provider_confirmed_not_sent'
        WHEN 'confirmed_transient_failure' THEN 'provider_confirmed_transient_failure'
        WHEN 'confirmed_permanent_failure' THEN 'provider_confirmed_permanent_failure'
        ELSE 'provider_outcome_uncertain'
      END
    );
    v_error_summary := COALESCE(
      p_error_summary,
      CASE p_outcome
        WHEN 'confirmed_not_sent' THEN 'Provider confirmed that no message was sent'
        WHEN 'confirmed_transient_failure' THEN 'Provider confirmed a transient failure and no message was sent'
        WHEN 'confirmed_permanent_failure' THEN 'Provider confirmed a permanent failure and no message was sent'
        ELSE 'Provider outcome could not be established'
      END
    );
    v_next_attempt := CASE WHEN v_failure_class = 'transient'
      THEN v_now + pg_catalog.make_interval(secs => LEAST(60 * pg_catalog.power(2::numeric, v_task.attempt_count - 1), 3600)::integer)
      ELSE v_now END;
    UPDATE public.email_dispatch_intents
       SET status = CASE WHEN p_outcome = 'uncertain' THEN 'uncertain' ELSE 'confirmed_not_sent' END,
           error_code = v_error_code, error_summary = v_error_summary,
           submitted_at = CASE WHEN p_outcome = 'uncertain' THEN COALESCE(submitted_at, v_now) ELSE submitted_at END,
           outcome_at = v_now
     WHERE id = p_intent_id RETURNING * INTO v_intent;
    UPDATE public.email_tasks
       SET status = 'failed', failure_class = CASE WHEN p_outcome = 'uncertain' THEN 'uncertain' ELSE v_failure_class END,
           next_attempt_at = v_next_attempt, last_error_code = v_error_code, last_error = v_error_summary,
           worker_id = NULL, claim_token = NULL, claimed_at = NULL, lease_expires_at = NULL
     WHERE id = p_task_id;
  END IF;
  RETURN v_intent;
END;
$function$;

CREATE OR REPLACE FUNCTION public.retry_email_task(
  p_task_id uuid, p_authenticated_actor_id uuid, p_reason text
)
RETURNS public.email_tasks
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_task public.email_tasks%ROWTYPE; v_profile public.profiles%ROWTYPE; v_agency_id uuid;
BEGIN
  SELECT * INTO v_profile FROM public.profiles WHERE id = p_authenticated_actor_id FOR SHARE;
  IF NOT FOUND OR NOT v_profile.is_active OR v_profile.role NOT IN ('admin','recruiter') THEN RAISE EXCEPTION 'Retry actor is not authorized' USING ERRCODE = '42501'; END IF;
  IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' THEN RAISE EXCEPTION 'Retry reason is required' USING ERRCODE = '22023'; END IF;
  SELECT id INTO v_agency_id FROM public.agency_settings WHERE singleton_key = 'agency' FOR SHARE;
  SELECT * INTO v_task FROM public.email_tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.agency_id IS DISTINCT FROM v_agency_id THEN RAISE EXCEPTION 'Email task does not belong to the agency' USING ERRCODE = '42501'; END IF;
  IF v_task.status <> 'failed' OR v_task.failure_class <> 'transient' OR v_task.attempt_count >= v_task.max_attempts THEN RAISE EXCEPTION 'Email task is not eligible for manual retry' USING ERRCODE = '55000'; END IF;
  IF EXISTS (SELECT 1 FROM public.email_dispatch_intents WHERE email_task_id = p_task_id AND status IN ('created','submitted','uncertain','held')) THEN RAISE EXCEPTION 'Email task has an active or unresolved dispatch intent' USING ERRCODE = '55000'; END IF;
  UPDATE public.email_tasks SET status = 'queued', failure_class = NULL, next_attempt_at = pg_catalog.now(), last_error = p_reason,
      worker_id = NULL, claim_token = NULL, claimed_at = NULL, lease_expires_at = NULL
    WHERE id = p_task_id RETURNING * INTO v_task;
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.recover_expired_email_dispatch_intents(p_batch_size integer)
RETURNS TABLE (intent_id uuid, task_id uuid, resulting_status text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_task public.email_tasks%ROWTYPE;
  v_intent public.email_dispatch_intents%ROWTYPE;
  v_now timestamptz := pg_catalog.clock_timestamp();
BEGIN
  IF p_batch_size IS NULL OR p_batch_size NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid recovery batch size' USING ERRCODE = '22023'; END IF;
  FOR v_task IN
    SELECT t.*
      FROM public.email_tasks t
     WHERE t.status = 'processing'
       AND t.lease_expires_at < v_now
       AND EXISTS (
         SELECT 1
           FROM public.email_dispatch_intents i
          WHERE i.email_task_id = t.id
            AND i.status IN ('created', 'submitted', 'uncertain', 'held')
       )
     ORDER BY t.lease_expires_at, t.id
     LIMIT p_batch_size
     FOR UPDATE SKIP LOCKED
  LOOP
    SELECT * INTO v_intent
      FROM public.email_dispatch_intents
     WHERE email_task_id = v_task.id
       AND status IN ('created', 'submitted', 'uncertain', 'held')
     ORDER BY requested_at, id
     LIMIT 1
     FOR UPDATE;

    IF NOT FOUND THEN
      CONTINUE;
    END IF;

    IF v_intent.status IN ('created', 'submitted') THEN
      UPDATE public.email_dispatch_intents SET status = 'held', outcome_at = v_now,
          error_code = 'lease_expired', error_summary = 'Dispatch intent held after worker lease expiry'
        WHERE id = v_intent.id
        RETURNING * INTO v_intent;
    END IF;
    UPDATE public.email_tasks SET status = 'failed',
        failure_class = CASE WHEN v_intent.status = 'uncertain' THEN 'uncertain' ELSE 'held' END,
        next_attempt_at = v_now,
        worker_id = NULL, claim_token = NULL, claimed_at = NULL, lease_expires_at = NULL
      WHERE id = v_task.id;
    intent_id := v_intent.id; task_id := v_task.id; resulting_status := v_intent.status; RETURN NEXT;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reconcile_email_dispatch_intent(
  p_intent_id uuid, p_authenticated_actor_id uuid, p_outcome text,
  p_provider_message_id text DEFAULT NULL, p_evidence jsonb DEFAULT '{}'::jsonb,
  p_reason text DEFAULT NULL
)
RETURNS public.email_dispatch_intents
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_profile public.profiles%ROWTYPE; v_intent public.email_dispatch_intents%ROWTYPE; v_task public.email_tasks%ROWTYPE; v_task_id uuid; v_agency_id uuid; v_now timestamptz := pg_catalog.clock_timestamp();
BEGIN
  SELECT * INTO v_profile FROM public.profiles WHERE id = p_authenticated_actor_id FOR SHARE;
  IF NOT FOUND OR NOT v_profile.is_active OR v_profile.role <> 'admin' THEN RAISE EXCEPTION 'Reconciliation actor is not authorized' USING ERRCODE = '42501'; END IF;
  IF p_outcome IS NULL OR p_outcome NOT IN ('confirmed_sent','confirmed_not_sent','unresolved') THEN RAISE EXCEPTION 'Unsupported reconciliation outcome' USING ERRCODE = '22023'; END IF;
  IF p_evidence IS NULL OR pg_catalog.jsonb_typeof(p_evidence) <> 'object' THEN RAISE EXCEPTION 'Reconciliation evidence must be a non-null JSON object' USING ERRCODE = '22023'; END IF;
  SELECT id INTO v_agency_id FROM public.agency_settings WHERE singleton_key = 'agency' FOR SHARE;
  SELECT email_task_id INTO v_task_id FROM public.email_dispatch_intents WHERE id = p_intent_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Dispatch intent does not exist' USING ERRCODE = '23503'; END IF;
  SELECT * INTO v_task FROM public.email_tasks WHERE id = v_task_id FOR UPDATE;
  SELECT * INTO v_intent FROM public.email_dispatch_intents WHERE id = p_intent_id FOR UPDATE;
  IF NOT FOUND OR v_task.agency_id IS DISTINCT FROM v_agency_id OR v_intent.status NOT IN ('uncertain','held') THEN RAISE EXCEPTION 'Intent is not eligible for reconciliation' USING ERRCODE = '55000'; END IF;
  IF p_outcome = 'confirmed_sent' THEN
    UPDATE public.email_dispatch_intents SET status = 'confirmed_sent', provider_message_id = p_provider_message_id, reconciliation_metadata = p_evidence, outcome_at = v_now WHERE id = p_intent_id RETURNING * INTO v_intent;
    UPDATE public.email_tasks SET status = 'sent', failure_class = NULL, provider_message_id = p_provider_message_id, worker_id = NULL, claim_token = NULL, claimed_at = NULL, lease_expires_at = NULL WHERE id = v_task.id;
  ELSIF p_outcome = 'confirmed_not_sent' THEN
    UPDATE public.email_dispatch_intents SET status = 'confirmed_not_sent', reconciliation_metadata = p_evidence, error_summary = p_reason, outcome_at = v_now WHERE id = p_intent_id RETURNING * INTO v_intent;
    UPDATE public.email_tasks
       SET status = 'failed',
           failure_class = CASE
             WHEN v_task.attempt_count < v_task.max_attempts THEN 'transient'
             ELSE 'permanent'
           END,
           next_attempt_at = v_now,
           worker_id = NULL, claim_token = NULL, claimed_at = NULL, lease_expires_at = NULL
     WHERE id = v_task.id;
  ELSE
    UPDATE public.email_dispatch_intents SET reconciliation_metadata = p_evidence, error_summary = p_reason WHERE id = p_intent_id RETURNING * INTO v_intent;
  END IF;
  RETURN v_intent;
END;
$function$;

ALTER TABLE public.email_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.email_dispatch_intents ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.email_tasks FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.email_dispatch_intents FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.email_dispatch_intents_validate_parent() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.email_dispatch_intents_guard_identity() FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.create_email_task(uuid,uuid,text,text,text,text,text,jsonb,boolean,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_email_task(uuid,uuid,text,text,text,text,text,jsonb,boolean,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.approve_email_task(uuid,uuid,text,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.approve_email_task(uuid,uuid,text,jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.cancel_email_task(uuid,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_email_task(uuid,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.claim_email_tasks(text,integer,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_email_tasks(text,integer,integer) TO service_role;
REVOKE ALL ON FUNCTION public.renew_email_task_lease(uuid,text,uuid,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.renew_email_task_lease(uuid,text,uuid,integer) TO service_role;
REVOKE ALL ON FUNCTION public.create_email_dispatch_intent(uuid,text,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_email_dispatch_intent(uuid,text,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.record_email_dispatch_outcome(uuid,uuid,text,uuid,text,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_email_dispatch_outcome(uuid,uuid,text,uuid,text,text,text,text) TO service_role;
REVOKE ALL ON FUNCTION public.retry_email_task(uuid,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.retry_email_task(uuid,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.recover_expired_email_dispatch_intents(integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.recover_expired_email_dispatch_intents(integer) TO service_role;
REVOKE ALL ON FUNCTION public.reconcile_email_dispatch_intent(uuid,uuid,text,text,jsonb,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_email_dispatch_intent(uuid,uuid,text,text,jsonb,text) TO service_role;
