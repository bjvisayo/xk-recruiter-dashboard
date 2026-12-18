-- XK Recruiter Dashboard
-- Migration 0005: CV versions, application answers and consent records
--
-- This migration intentionally contains no RLS policies, Storage objects,
-- assessments, queues, synchronization, activity logs or email workflow.

CREATE TABLE public.cv_versions (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  application_id uuid NOT NULL,
  version_number integer NOT NULL,
  storage_path text NOT NULL,
  original_filename text NOT NULL,
  mime_type text NOT NULL,
  file_size_bytes bigint NOT NULL,
  sha256_hash text,
  is_current boolean NOT NULL DEFAULT false,
  extraction_status text NOT NULL DEFAULT 'pending',
  extracted_text text,
  extraction_error text,
  uploaded_by uuid,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT cv_versions_pkey
    PRIMARY KEY (id),
  CONSTRAINT cv_versions_application_fkey
    FOREIGN KEY (application_id)
    REFERENCES public.applications (id)
    ON DELETE RESTRICT,
  CONSTRAINT cv_versions_uploaded_by_fkey
    FOREIGN KEY (uploaded_by)
    REFERENCES public.profiles (id)
    ON DELETE SET NULL,
  CONSTRAINT cv_versions_version_number_check
    CHECK (version_number > 0),
  CONSTRAINT cv_versions_storage_path_check
    CHECK (storage_path ~ '[^[:space:]]'),
  CONSTRAINT cv_versions_original_filename_check
    CHECK (original_filename ~ '[^[:space:]]'),
  CONSTRAINT cv_versions_mime_type_check
    CHECK (
      mime_type IN (
        'application/pdf',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
      )
    ),
  CONSTRAINT cv_versions_file_size_check
    CHECK (file_size_bytes > 0),
  CONSTRAINT cv_versions_sha256_hash_check
    CHECK (
      sha256_hash IS NULL
      OR sha256_hash ~ '^[0-9A-Fa-f]{64}$'
    ),
  CONSTRAINT cv_versions_extraction_status_check
    CHECK (
      extraction_status IN (
        'pending',
        'processing',
        'completed',
        'needs_manual_review',
        'failed'
      )
    ),
  CONSTRAINT cv_versions_application_version_key
    UNIQUE (application_id, version_number)
);

CREATE UNIQUE INDEX cv_versions_one_current_idx
  ON public.cv_versions (application_id)
  WHERE is_current = true;

CREATE INDEX cv_versions_application_created_at_idx
  ON public.cv_versions (application_id, created_at DESC);

CREATE TABLE public.application_answers (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  application_id uuid NOT NULL,
  job_question_id uuid NOT NULL,
  answer_text text,
  answer_json jsonb,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT application_answers_pkey
    PRIMARY KEY (id),
  CONSTRAINT application_answers_application_fkey
    FOREIGN KEY (application_id)
    REFERENCES public.applications (id)
    ON DELETE RESTRICT,
  CONSTRAINT application_answers_question_fkey
    FOREIGN KEY (job_question_id)
    REFERENCES public.job_questions (id)
    ON DELETE RESTRICT,
  CONSTRAINT application_answers_value_check
    CHECK (
      (
        answer_text IS NOT NULL
        AND answer_text ~ '[^[:space:]]'
      )
      OR answer_json IS NOT NULL
    ),
  CONSTRAINT application_answers_application_question_key
    UNIQUE (application_id, job_question_id)
);

CREATE INDEX application_answers_job_question_idx
  ON public.application_answers (job_question_id);

CREATE TABLE public.consent_records (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  candidate_id uuid NOT NULL,
  application_id uuid NOT NULL,
  consent_type text NOT NULL,
  basis text NOT NULL,
  policy_version text NOT NULL,
  confirmed_by_candidate boolean,
  declared_by_profile_id uuid,
  captured_at timestamptz NOT NULL,
  capture_method text NOT NULL,
  CONSTRAINT consent_records_pkey
    PRIMARY KEY (id),
  CONSTRAINT consent_records_candidate_fkey
    FOREIGN KEY (candidate_id)
    REFERENCES public.candidates (id)
    ON DELETE RESTRICT,
  CONSTRAINT consent_records_application_fkey
    FOREIGN KEY (application_id)
    REFERENCES public.applications (id)
    ON DELETE RESTRICT,
  CONSTRAINT consent_records_declared_by_fkey
    FOREIGN KEY (declared_by_profile_id)
    REFERENCES public.profiles (id)
    ON DELETE SET NULL,
  CONSTRAINT consent_records_type_check
    CHECK (consent_type ~ '[^[:space:]]'),
  CONSTRAINT consent_records_basis_check
    CHECK (basis ~ '[^[:space:]]'),
  CONSTRAINT consent_records_policy_version_check
    CHECK (policy_version ~ '[^[:space:]]'),
  CONSTRAINT consent_records_capture_method_check
    CHECK (capture_method IN ('public_form', 'manual_entry', 'other'))
);

CREATE INDEX consent_records_application_captured_at_idx
  ON public.consent_records (application_id, captured_at DESC);

CREATE INDEX consent_records_candidate_captured_at_idx
  ON public.consent_records (candidate_id, captured_at DESC);

CREATE OR REPLACE FUNCTION public.validate_application_answer_job_version()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_application_job_version_id uuid;
  v_question_job_version_id uuid;
BEGIN
  IF TG_OP = 'UPDATE'
     AND (
       OLD.application_id IS DISTINCT FROM NEW.application_id
       OR OLD.job_question_id IS DISTINCT FROM NEW.job_question_id
     ) THEN
    RAISE EXCEPTION 'An application answer relationship cannot be changed: %', OLD.id
      USING ERRCODE = '55000';
  END IF;

  SELECT applied_job_version_id
    INTO v_application_job_version_id
    FROM public.applications
   WHERE id = NEW.application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', NEW.application_id
      USING ERRCODE = '23503';
  END IF;

  SELECT job_version_id
    INTO v_question_job_version_id
    FROM public.job_questions
   WHERE id = NEW.job_question_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Job question does not exist: %', NEW.job_question_id
      USING ERRCODE = '23503';
  END IF;

  IF v_question_job_version_id IS DISTINCT FROM v_application_job_version_id THEN
    RAISE EXCEPTION 'Application answer question does not belong to the application job version: %',
      NEW.job_question_id
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.validate_consent_application_candidate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_application_candidate_id uuid;
BEGIN
  SELECT candidate_id
    INTO v_application_candidate_id
    FROM public.applications
   WHERE id = NEW.application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', NEW.application_id
      USING ERRCODE = '23503';
  END IF;

  IF v_application_candidate_id IS DISTINCT FROM NEW.candidate_id THEN
    RAISE EXCEPTION 'Consent candidate does not match the application candidate: %',
      NEW.application_id
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_consent_record_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  RAISE EXCEPTION 'Consent records are immutable: %', OLD.id
    USING ERRCODE = '55000';
END;
$$;

CREATE OR REPLACE FUNCTION public.replace_cv_version(
  p_application_id uuid,
  p_cv_version_id uuid,
  p_storage_path text,
  p_original_filename text,
  p_mime_type text,
  p_file_size_bytes bigint,
  p_sha256_hash text DEFAULT NULL,
  p_uploaded_by_profile_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_max_bytes bigint;
  v_next_version integer;
  v_expected_path text;
  v_actor_valid boolean;
BEGIN
  PERFORM 1
    FROM public.applications
   WHERE id = p_application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id
      USING ERRCODE = '23503';
  END IF;

  SELECT default_cv_max_bytes
    INTO v_max_bytes
    FROM public.agency_settings
   WHERE singleton_key = 'agency'
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Agency settings do not exist'
      USING ERRCODE = '55000';
  END IF;

  IF p_file_size_bytes IS NULL OR p_file_size_bytes <= 0 THEN
    RAISE EXCEPTION 'CV file size must be positive'
      USING ERRCODE = '22023';
  END IF;

  IF p_file_size_bytes > v_max_bytes THEN
    RAISE EXCEPTION 'CV file exceeds the configured maximum size'
      USING ERRCODE = '22023';
  END IF;

  IF p_cv_version_id IS NULL
     OR p_storage_path IS NULL
     OR p_storage_path !~ '[^[:space:]]'
     OR p_original_filename IS NULL
     OR p_original_filename !~ '[^[:space:]]'
     OR pg_catalog.strpos(p_original_filename, '/') > 0
     OR pg_catalog.strpos(p_original_filename, pg_catalog.chr(92)) > 0
     OR pg_catalog.strpos(p_original_filename, '..') > 0 THEN
    RAISE EXCEPTION 'Invalid CV storage path or filename'
      USING ERRCODE = '22023';
  END IF;

  v_expected_path := pg_catalog.format(
    'applications/%s/cv/%s/%s',
    p_application_id,
    p_cv_version_id,
    p_original_filename
  );

  IF p_storage_path <> v_expected_path THEN
    RAISE EXCEPTION 'CV storage path does not match the application and version'
      USING ERRCODE = '22023';
  END IF;

  IF p_uploaded_by_profile_id IS NOT NULL THEN
    SELECT is_active AND role IN ('admin', 'recruiter')
      INTO v_actor_valid
      FROM public.profiles
     WHERE id = p_uploaded_by_profile_id
     FOR SHARE;

    IF NOT COALESCE(v_actor_valid, false) THEN
      RAISE EXCEPTION 'CV uploader is not an active authorized staff member: %',
        p_uploaded_by_profile_id
        USING ERRCODE = '42501';
    END IF;
  END IF;

  SELECT COALESCE(MAX(version_number), 0) + 1
    INTO v_next_version
    FROM public.cv_versions
   WHERE application_id = p_application_id;

  UPDATE public.cv_versions
     SET is_current = false
   WHERE application_id = p_application_id
     AND is_current = true;

  INSERT INTO public.cv_versions (
    id,
    application_id,
    version_number,
    storage_path,
    original_filename,
    mime_type,
    file_size_bytes,
    sha256_hash,
    is_current,
    extraction_status,
    uploaded_by
  )
  VALUES (
    p_cv_version_id,
    p_application_id,
    v_next_version,
    p_storage_path,
    p_original_filename,
    p_mime_type,
    p_file_size_bytes,
    p_sha256_hash,
    true,
    'pending',
    p_uploaded_by_profile_id
  );

  RETURN p_cv_version_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_application_answer(
  p_application_id uuid,
  p_job_question_id uuid,
  p_answer_text text DEFAULT NULL,
  p_answer_json jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_answer_id uuid;
BEGIN
  IF (
    p_answer_text IS NULL
    OR p_answer_text !~ '[^[:space:]]'
  ) AND p_answer_json IS NULL THEN
    RAISE EXCEPTION 'An answer must contain text or JSON'
      USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.application_answers (
    application_id,
    job_question_id,
    answer_text,
    answer_json
  )
  VALUES (
    p_application_id,
    p_job_question_id,
    p_answer_text,
    p_answer_json
  )
  ON CONFLICT (application_id, job_question_id)
  DO UPDATE SET
    answer_text = EXCLUDED.answer_text,
    answer_json = EXCLUDED.answer_json
  RETURNING id INTO v_answer_id;

  RETURN v_answer_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_consent(
  p_application_id uuid,
  p_consent_type text,
  p_basis text,
  p_policy_version text,
  p_confirmed_by_candidate boolean DEFAULT NULL,
  p_capture_method text DEFAULT 'other',
  p_declared_by_profile_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_candidate_id uuid;
  v_actor_valid boolean;
  v_consent_id uuid;
BEGIN
  SELECT candidate_id
    INTO v_candidate_id
    FROM public.applications
   WHERE id = p_application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id
      USING ERRCODE = '23503';
  END IF;

  IF p_capture_method IS NULL
     OR p_capture_method NOT IN ('public_form', 'manual_entry', 'other') THEN
    RAISE EXCEPTION 'Unsupported consent capture method'
      USING ERRCODE = '22023';
  END IF;

  IF p_consent_type IS NULL OR p_consent_type !~ '[^[:space:]]'
     OR p_basis IS NULL OR p_basis !~ '[^[:space:]]'
     OR p_policy_version IS NULL OR p_policy_version !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Consent type, basis and policy version are required'
      USING ERRCODE = '22023';
  END IF;

  IF p_capture_method = 'public_form' THEN
    IF p_declared_by_profile_id IS NOT NULL THEN
      RAISE EXCEPTION 'Public consent cannot declare a staff actor'
        USING ERRCODE = '22023';
    END IF;

    IF p_consent_type = 'cv_ai_processing'
       AND p_confirmed_by_candidate IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'Public CV AI processing consent must be explicitly confirmed'
        USING ERRCODE = '22023';
    END IF;
  ELSIF p_capture_method IN ('manual_entry', 'other') THEN
    IF p_declared_by_profile_id IS NULL THEN
      RAISE EXCEPTION 'This consent capture method requires a trusted staff actor'
        USING ERRCODE = '22023';
    END IF;

    SELECT is_active AND role IN ('admin', 'recruiter')
      INTO v_actor_valid
      FROM public.profiles
     WHERE id = p_declared_by_profile_id
     FOR SHARE;

    IF NOT COALESCE(v_actor_valid, false) THEN
      RAISE EXCEPTION 'Consent actor is not an active authorized staff member: %',
        p_declared_by_profile_id
        USING ERRCODE = '42501';
    END IF;
  END IF;

  INSERT INTO public.consent_records (
    candidate_id,
    application_id,
    consent_type,
    basis,
    policy_version,
    confirmed_by_candidate,
    declared_by_profile_id,
    captured_at,
    capture_method
  )
  VALUES (
    v_candidate_id,
    p_application_id,
    p_consent_type,
    p_basis,
    p_policy_version,
    p_confirmed_by_candidate,
    p_declared_by_profile_id,
    pg_catalog.now(),
    p_capture_method
  )
  RETURNING id INTO v_consent_id;

  RETURN v_consent_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_cv_extraction_result(
  p_cv_version_id uuid,
  p_extraction_status text,
  p_extracted_text text DEFAULT NULL,
  p_extraction_error text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_current_status text;
BEGIN
  SELECT extraction_status
    INTO v_current_status
    FROM public.cv_versions
   WHERE id = p_cv_version_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'CV version does not exist: %', p_cv_version_id
      USING ERRCODE = '23503';
  END IF;

  IF p_extraction_status IS NULL
     OR p_extraction_status NOT IN (
    'processing',
    'completed',
    'needs_manual_review',
    'failed'
  ) THEN
    RAISE EXCEPTION 'Unsupported extraction result status: %', p_extraction_status
      USING ERRCODE = '22023';
  END IF;

  IF v_current_status = 'pending' AND p_extraction_status <> 'processing' THEN
    RAISE EXCEPTION 'A pending CV must transition to processing first'
      USING ERRCODE = '55000';
  END IF;

  IF v_current_status = 'pending' AND p_extraction_status = 'processing' THEN
    UPDATE public.cv_versions
       SET extraction_status = 'processing',
           extracted_text = NULL,
           extraction_error = NULL
     WHERE id = p_cv_version_id;

    RETURN p_cv_version_id;
  END IF;

  IF v_current_status <> 'processing' THEN
    RAISE EXCEPTION 'CV version is not in processing state: %', p_cv_version_id
      USING ERRCODE = '55000';
  END IF;

  IF p_extraction_status = 'processing' THEN
    RAISE EXCEPTION 'A processing CV requires a terminal extraction result: %',
      p_cv_version_id
      USING ERRCODE = '55000';
  END IF;

  IF p_extraction_status = 'completed'
     AND (
       p_extracted_text IS NULL
       OR p_extracted_text !~ '[^[:space:]]'
     ) THEN
    RAISE EXCEPTION 'Completed extraction requires usable text'
      USING ERRCODE = '22023';
  END IF;

  UPDATE public.cv_versions
     SET extraction_status = p_extraction_status,
         extracted_text = p_extracted_text,
         extraction_error = p_extraction_error
   WHERE id = p_cv_version_id;

  RETURN p_cv_version_id;
END;
$$;

CREATE TRIGGER application_answers_validate_job_version
  BEFORE INSERT OR UPDATE ON public.application_answers
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_application_answer_job_version();

CREATE TRIGGER consent_records_validate_application_candidate
  BEFORE INSERT ON public.consent_records
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_consent_application_candidate();

CREATE TRIGGER consent_records_guard_immutability
  BEFORE UPDATE OR DELETE ON public.consent_records
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_consent_record_immutability();

REVOKE ALL ON TABLE public.cv_versions FROM PUBLIC;
REVOKE ALL ON TABLE public.cv_versions FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.application_answers FROM PUBLIC;
REVOKE ALL ON TABLE public.application_answers FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.consent_records FROM PUBLIC;
REVOKE ALL ON TABLE public.consent_records FROM anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.validate_application_answer_job_version()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.validate_consent_application_candidate()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.guard_consent_record_immutability()
  FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.replace_cv_version(uuid, uuid, text, text, text, bigint, text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.replace_cv_version(uuid, uuid, text, text, text, bigint, text, uuid)
  TO service_role;

REVOKE ALL ON FUNCTION public.record_application_answer(uuid, uuid, text, jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_application_answer(uuid, uuid, text, jsonb)
  TO service_role;

REVOKE ALL ON FUNCTION public.record_consent(uuid, text, text, text, boolean, text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_consent(uuid, text, text, text, boolean, text, uuid)
  TO service_role;

REVOKE ALL ON FUNCTION public.record_cv_extraction_result(uuid, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_cv_extraction_result(uuid, text, text, text)
  TO service_role;
