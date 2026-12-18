-- XK Recruiter Dashboard
-- Migration 0004: candidates and applications
--
-- This migration intentionally contains no RLS policies, Storage objects,
-- candidate merge workflow, status history, assignment history, CV tables,
-- assessments, queues, synchronization, or email workflow.

CREATE TABLE public.candidates (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  first_name text NOT NULL,
  last_name text NOT NULL,
  email text NOT NULL,
  normalized_email text GENERATED ALWAYS AS (
    pg_catalog.lower(pg_catalog.btrim(email))
  ) STORED,
  phone text,
  location text,
  linkedin_url text,
  portfolio_url text,
  professional_summary text,
  is_archived boolean NOT NULL DEFAULT false,
  merged_into_candidate_id uuid,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT candidates_pkey
    PRIMARY KEY (id),
  CONSTRAINT candidates_normalized_email_key
    UNIQUE (normalized_email),
  CONSTRAINT candidates_merged_into_fkey
    FOREIGN KEY (merged_into_candidate_id)
    REFERENCES public.candidates (id)
    ON DELETE RESTRICT,
  CONSTRAINT candidates_first_name_check
    CHECK (pg_catalog.btrim(first_name) <> ''),
  CONSTRAINT candidates_last_name_check
    CHECK (pg_catalog.btrim(last_name) <> ''),
  CONSTRAINT candidates_email_check
    CHECK (pg_catalog.btrim(email) <> ''),
  CONSTRAINT candidates_normalized_email_check
    CHECK (pg_catalog.btrim(normalized_email) <> ''),
  CONSTRAINT candidates_not_self_merged_check
    CHECK (
      merged_into_candidate_id IS NULL
      OR merged_into_candidate_id <> id
    )
);

CREATE TABLE public.applications (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  application_ref text NOT NULL,
  candidate_id uuid NOT NULL,
  job_id uuid NOT NULL,
  applied_job_version_id uuid NOT NULL,
  assigned_recruiter_id uuid,
  source text NOT NULL,
  source_details text,
  status text NOT NULL DEFAULT 'new',
  is_archived boolean NOT NULL DEFAULT false,
  withdrawal_reason text,
  withdrawn_at timestamptz,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT applications_pkey
    PRIMARY KEY (id),
  CONSTRAINT applications_application_ref_key
    UNIQUE (application_ref),
  CONSTRAINT applications_candidate_job_key
    UNIQUE (candidate_id, job_id),
  CONSTRAINT applications_candidate_fkey
    FOREIGN KEY (candidate_id)
    REFERENCES public.candidates (id)
    ON DELETE RESTRICT,
  CONSTRAINT applications_job_fkey
    FOREIGN KEY (job_id)
    REFERENCES public.jobs (id)
    ON DELETE RESTRICT,
  CONSTRAINT applications_job_version_fkey
    FOREIGN KEY (applied_job_version_id, job_id)
    REFERENCES public.job_versions (id, job_id)
    ON DELETE RESTRICT,
  CONSTRAINT applications_assigned_recruiter_fkey
    FOREIGN KEY (assigned_recruiter_id)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT applications_created_by_fkey
    FOREIGN KEY (created_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT applications_source_check
    CHECK (source IN ('website', 'linkedin', 'email', 'manual_entry', 'other')),
  CONSTRAINT applications_status_check
    CHECK (
      status IN (
        'new',
        'screening',
        'shortlisted',
        'interview_scheduled',
        'interviewed',
        'hired',
        'rejected',
        'on_hold',
        'withdrawn'
      )
    ),
  CONSTRAINT applications_withdrawal_consistency_check
    CHECK (
      (status = 'withdrawn' AND withdrawn_at IS NOT NULL)
      OR (status <> 'withdrawn' AND withdrawn_at IS NULL)
    )
);

CREATE INDEX applications_status_created_at_idx
  ON public.applications (status, created_at DESC);

CREATE INDEX applications_job_status_created_at_idx
  ON public.applications (job_id, status, created_at DESC);

CREATE INDEX applications_assigned_recruiter_status_created_at_idx
  ON public.applications (assigned_recruiter_id, status, created_at DESC);

CREATE INDEX applications_candidate_created_at_idx
  ON public.applications (candidate_id, created_at DESC);

CREATE INDEX applications_job_version_job_idx
  ON public.applications (applied_job_version_id, job_id);

CREATE OR REPLACE FUNCTION public.validate_application_job_version()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_job_status text;
  v_version_job_id uuid;
  v_version_published_at timestamptz;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD.job_id IS DISTINCT FROM NEW.job_id
       OR OLD.applied_job_version_id IS DISTINCT FROM NEW.applied_job_version_id THEN
      RAISE EXCEPTION 'An application job or applied version cannot be changed: %', OLD.id
        USING ERRCODE = '55000';
    END IF;

    -- Existing applications remain manageable after their job is paused or
    -- closed. Relationship validation is performed only on INSERT.
    RETURN NEW;
  END IF;

  -- This lock order matches create_application() and Migration 0003's
  -- publication function: parent job first, then job version.
  SELECT status
    INTO v_job_status
    FROM public.jobs
   WHERE id = NEW.job_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application job does not exist: %', NEW.job_id
      USING ERRCODE = '23503';
  END IF;

  SELECT job_id, published_at
    INTO v_version_job_id, v_version_published_at
    FROM public.job_versions
   WHERE id = NEW.applied_job_version_id
   FOR UPDATE;

  IF NOT FOUND OR v_version_job_id IS DISTINCT FROM NEW.job_id THEN
    RAISE EXCEPTION 'Applied job version does not belong to the application job: %',
      NEW.applied_job_version_id
      USING ERRCODE = '23514';
  END IF;

  IF v_job_status <> 'published' THEN
    RAISE EXCEPTION 'Applications require a published job: %', NEW.job_id
      USING ERRCODE = '23514';
  END IF;

  IF v_version_published_at IS NULL THEN
    RAISE EXCEPTION 'Applications require a published job version: %',
      NEW.applied_job_version_id
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_application(
  p_submission_context text,
  p_first_name text,
  p_last_name text,
  p_email text,
  p_job_id uuid,
  p_applied_job_version_id uuid,
  p_source text,
  p_source_details text DEFAULT NULL,
  p_phone text DEFAULT NULL,
  p_location text DEFAULT NULL,
  p_linkedin_url text DEFAULT NULL,
  p_portfolio_url text DEFAULT NULL,
  p_professional_summary text DEFAULT NULL,
  p_created_by_profile_id uuid DEFAULT NULL
)
RETURNS TABLE (
  outcome text,
  application_id uuid,
  application_ref text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_normalized_email text;
  v_candidate_id uuid;
  v_candidate_created boolean := false;
  v_job_status text;
  v_job_default_recruiter_id uuid;
  v_job_current_version_id uuid;
  v_version_job_id uuid;
  v_version_published_at timestamptz;
  v_assigned_recruiter_id uuid;
  v_application_id uuid;
  v_application_ref text;
  v_profile public.profiles%ROWTYPE;
  v_manual_actor_found boolean := false;
  v_manual_actor_valid boolean := false;
BEGIN
  IF p_submission_context IS NULL
     OR p_submission_context NOT IN ('public', 'manual') THEN
    RAISE EXCEPTION 'Unsupported application submission context'
      USING ERRCODE = '22023';
  END IF;

  IF p_source IS NULL
     OR p_source NOT IN ('website', 'linkedin', 'email', 'manual_entry', 'other') THEN
    RAISE EXCEPTION 'Unsupported application source'
      USING ERRCODE = '22023';
  END IF;

  IF p_submission_context = 'manual' THEN
    IF p_source <> 'manual_entry' OR p_created_by_profile_id IS NULL THEN
      RAISE EXCEPTION 'Manual applications require manual_entry and a trusted staff actor'
        USING ERRCODE = '22023';
    END IF;
  ELSE
    IF p_source = 'manual_entry' OR p_created_by_profile_id IS NOT NULL THEN
      RAISE EXCEPTION 'Public applications cannot contain a staff actor or manual_entry source'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  v_normalized_email := pg_catalog.lower(pg_catalog.btrim(p_email));

  IF v_normalized_email = '' THEN
    RAISE EXCEPTION 'Candidate email is required'
      USING ERRCODE = '22023';
  END IF;

  -- Lock the parent job first, matching publication and trigger lock order.
  SELECT status, default_recruiter_id, current_job_version_id
    INTO v_job_status, v_job_default_recruiter_id, v_job_current_version_id
    FROM public.jobs
   WHERE id = p_job_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application job does not exist: %', p_job_id
      USING ERRCODE = '23503';
  END IF;

  -- Lock the selected version second.
  SELECT job_id, published_at
    INTO v_version_job_id, v_version_published_at
    FROM public.job_versions
   WHERE id = p_applied_job_version_id
   FOR UPDATE;

  IF NOT FOUND OR v_version_job_id IS DISTINCT FROM p_job_id THEN
    RAISE EXCEPTION 'Applied job version does not belong to the requested job: %',
      p_applied_job_version_id
      USING ERRCODE = '23514';
  END IF;

  IF v_job_status <> 'published' THEN
    RAISE EXCEPTION 'Applications require a published job: %', p_job_id
      USING ERRCODE = '23514';
  END IF;

  IF v_version_published_at IS NULL THEN
    RAISE EXCEPTION 'Applications require a published job version: %',
      p_applied_job_version_id
      USING ERRCODE = '23514';
  END IF;

  IF p_submission_context = 'public'
     AND v_job_current_version_id IS DISTINCT FROM p_applied_job_version_id THEN
    RAISE EXCEPTION 'Public applications require the current published job version: %',
      p_applied_job_version_id
      USING ERRCODE = '23514';
  END IF;

  -- Lock all relevant profile rows together in ascending UUID order. This
  -- follows the job -> job version -> profile order and avoids separate
  -- actor/recruiter lock paths acquiring the same rows differently.
  FOR v_profile IN
    SELECT *
      FROM public.profiles
     WHERE id IN (p_created_by_profile_id, v_job_default_recruiter_id)
     ORDER BY id
     FOR SHARE
  LOOP
    IF p_submission_context = 'manual'
       AND v_profile.id = p_created_by_profile_id THEN
      v_manual_actor_found := true;
      v_manual_actor_valid := v_profile.is_active
        AND v_profile.role IN ('admin', 'recruiter');
    END IF;

    IF v_profile.id = v_job_default_recruiter_id
       AND v_profile.is_active THEN
      v_assigned_recruiter_id := v_profile.id;
    END IF;
  END LOOP;

  IF p_submission_context = 'manual'
     AND (NOT v_manual_actor_found OR NOT v_manual_actor_valid) THEN
    RAISE EXCEPTION 'The trusted staff actor is not active: %',
      p_created_by_profile_id
      USING ERRCODE = '42501';
  END IF;

  -- The generated normalized_email value applies the same database rule as
  -- this lookup. The conflict path never updates an existing candidate.
  INSERT INTO public.candidates (
    first_name,
    last_name,
    email,
    phone,
    location,
    linkedin_url,
    portfolio_url,
    professional_summary
  )
  VALUES (
    p_first_name,
    p_last_name,
    p_email,
    p_phone,
    p_location,
    p_linkedin_url,
    p_portfolio_url,
    p_professional_summary
  )
  ON CONFLICT (normalized_email) DO NOTHING
  RETURNING id INTO v_candidate_id;

  IF v_candidate_id IS NOT NULL THEN
    v_candidate_created := true;
  ELSE
    SELECT id
      INTO v_candidate_id
      FROM public.candidates
     WHERE normalized_email = v_normalized_email
     FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Candidate resolution failed for normalized email'
        USING ERRCODE = '40001';
    END IF;
  END IF;

  v_application_ref := public.generate_application_ref();

  INSERT INTO public.applications (
    application_ref,
    candidate_id,
    job_id,
    applied_job_version_id,
    assigned_recruiter_id,
    source,
    source_details,
    created_by
  )
  VALUES (
    v_application_ref,
    v_candidate_id,
    p_job_id,
    p_applied_job_version_id,
    v_assigned_recruiter_id,
    p_source,
    p_source_details,
    p_created_by_profile_id
  )
  ON CONFLICT (candidate_id, job_id) DO NOTHING
  RETURNING id INTO v_application_id;

  IF v_application_id IS NULL THEN
    -- A newly created candidate cannot normally have an existing application,
    -- but clean it up defensively if a legacy inconsistency is encountered.
    IF v_candidate_created THEN
      DELETE FROM public.candidates
       WHERE id = v_candidate_id
         AND NOT EXISTS (
           SELECT 1
             FROM public.applications
            WHERE candidate_id = v_candidate_id
         );
    END IF;

    RETURN QUERY
    SELECT
      'already_applied'::text,
      NULL::uuid,
      NULL::text;
    RETURN;
  END IF;

  RETURN QUERY
  SELECT
    'created'::text,
    v_application_id,
    v_application_ref;
END;
$$;

CREATE TRIGGER candidates_set_updated_at
  BEFORE UPDATE ON public.candidates
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER applications_set_updated_at
  BEFORE UPDATE ON public.applications
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER applications_validate_job_version
  BEFORE INSERT OR UPDATE ON public.applications
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_application_job_version();

REVOKE ALL ON TABLE public.candidates FROM PUBLIC;
REVOKE ALL ON TABLE public.candidates FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.applications FROM PUBLIC;
REVOKE ALL ON TABLE public.applications FROM anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.validate_application_job_version()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.create_application(
  text, text, text, text, uuid, uuid, text, text, text, text, text, text, text, uuid
)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_application(
  text, text, text, text, uuid, uuid, text, text, text, text, text, text, text, uuid
)
  TO service_role;

