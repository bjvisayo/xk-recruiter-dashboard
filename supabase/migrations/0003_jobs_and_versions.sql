-- XK Recruiter Dashboard
-- Migration 0003: jobs and job versions
--
-- This migration intentionally contains only jobs, immutable/versioned job
-- configuration, publication enforcement, and related database helpers.
-- Applications, assessments, candidates, RLS, and Storage are deferred.

CREATE TABLE public.jobs (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  job_ref text NOT NULL DEFAULT public.generate_job_ref(),
  title text NOT NULL,
  department text,
  location text,
  employment_type text,
  status text NOT NULL DEFAULT 'draft',
  default_recruiter_id uuid,
  created_by uuid NOT NULL,
  published_at timestamptz,
  closed_at timestamptz,
  current_job_version_id uuid,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT jobs_pkey
    PRIMARY KEY (id),
  CONSTRAINT jobs_job_ref_key
    UNIQUE (job_ref),
  CONSTRAINT jobs_default_recruiter_fkey
    FOREIGN KEY (default_recruiter_id)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT jobs_created_by_fkey
    FOREIGN KEY (created_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT jobs_status_check
    CHECK (status IN ('draft', 'published', 'paused', 'closed', 'archived')),
  CONSTRAINT jobs_title_check
    CHECK (pg_catalog.btrim(title) <> '')
);

CREATE TABLE public.job_versions (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  job_id uuid NOT NULL,
  version_number integer NOT NULL,
  title text NOT NULL,
  department text,
  location text,
  employment_type text,
  description text NOT NULL,
  responsibilities text,
  requirements text NOT NULL,
  assessment_instructions text,
  threshold_shortlist_min numeric(5,2) NOT NULL DEFAULT 75,
  threshold_maybe_min numeric(5,2) NOT NULL DEFAULT 45,
  min_evidence_coverage_percent numeric(5,2),
  published_by uuid,
  published_at timestamptz,
  change_summary text,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT job_versions_pkey
    PRIMARY KEY (id),
  CONSTRAINT job_versions_id_job_id_key
    UNIQUE (id, job_id),
  CONSTRAINT job_versions_job_version_key
    UNIQUE (job_id, version_number),
  CONSTRAINT job_versions_job_fkey
    FOREIGN KEY (job_id)
    REFERENCES public.jobs (id)
    ON DELETE RESTRICT,
  CONSTRAINT job_versions_published_by_fkey
    FOREIGN KEY (published_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT job_versions_version_number_check
    CHECK (version_number >= 1),
  CONSTRAINT job_versions_title_check
    CHECK (pg_catalog.btrim(title) <> ''),
  CONSTRAINT job_versions_description_check
    CHECK (pg_catalog.btrim(description) <> ''),
  CONSTRAINT job_versions_requirements_check
    CHECK (pg_catalog.btrim(requirements) <> ''),
  CONSTRAINT job_versions_threshold_shortlist_check
    CHECK (threshold_shortlist_min BETWEEN 0 AND 100),
  CONSTRAINT job_versions_threshold_maybe_check
    CHECK (threshold_maybe_min BETWEEN 0 AND 100),
  CONSTRAINT job_versions_threshold_order_check
    CHECK (threshold_maybe_min <= threshold_shortlist_min),
  CONSTRAINT job_versions_evidence_threshold_check
    CHECK (
      min_evidence_coverage_percent IS NULL
      OR min_evidence_coverage_percent BETWEEN 0 AND 100
    ),
  CONSTRAINT job_versions_publication_fields_check
    CHECK (
      (published_at IS NULL AND published_by IS NULL)
      OR (
        published_at IS NOT NULL
        AND published_by IS NOT NULL
        AND min_evidence_coverage_percent IS NOT NULL
      )
    )
);

-- The composite foreign key enforces that a job's current version belongs to
-- that same job, not merely that the version UUID exists.
ALTER TABLE public.jobs
  ADD CONSTRAINT jobs_current_job_version_fkey
  FOREIGN KEY (current_job_version_id, id)
  REFERENCES public.job_versions (id, job_id)
  ON DELETE RESTRICT;

CREATE TABLE public.job_criteria (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  job_version_id uuid NOT NULL,
  criterion_key text NOT NULL,
  label text NOT NULL,
  description text NOT NULL,
  weight numeric(6,3) NOT NULL,
  sort_order integer NOT NULL,
  is_required boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT job_criteria_pkey
    PRIMARY KEY (id),
  CONSTRAINT job_criteria_version_key
    UNIQUE (job_version_id, criterion_key),
  CONSTRAINT job_criteria_version_fkey
    FOREIGN KEY (job_version_id)
    REFERENCES public.job_versions (id)
    ON DELETE RESTRICT,
  CONSTRAINT job_criteria_key_check
    CHECK (pg_catalog.btrim(criterion_key) <> ''),
  CONSTRAINT job_criteria_label_check
    CHECK (pg_catalog.btrim(label) <> ''),
  CONSTRAINT job_criteria_description_check
    CHECK (pg_catalog.btrim(description) <> ''),
  CONSTRAINT job_criteria_weight_check
    CHECK (weight >= 0),
  CONSTRAINT job_criteria_sort_order_check
    CHECK (sort_order >= 0)
);

CREATE TABLE public.job_questions (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  job_version_id uuid NOT NULL,
  question_key text NOT NULL,
  question_text text NOT NULL,
  question_type text NOT NULL,
  options jsonb,
  is_required boolean NOT NULL DEFAULT false,
  sort_order integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT job_questions_pkey
    PRIMARY KEY (id),
  CONSTRAINT job_questions_version_key
    UNIQUE (job_version_id, question_key),
  CONSTRAINT job_questions_version_fkey
    FOREIGN KEY (job_version_id)
    REFERENCES public.job_versions (id)
    ON DELETE RESTRICT,
  CONSTRAINT job_questions_key_check
    CHECK (pg_catalog.btrim(question_key) <> ''),
  CONSTRAINT job_questions_text_check
    CHECK (pg_catalog.btrim(question_text) <> ''),
  CONSTRAINT job_questions_type_check
    CHECK (question_type IN ('short_text', 'long_text', 'dropdown', 'yes_no')),
  CONSTRAINT job_questions_sort_order_check
    CHECK (sort_order >= 0)
);

CREATE INDEX jobs_status_created_at_idx
  ON public.jobs (status, created_at DESC);

CREATE INDEX jobs_default_recruiter_idx
  ON public.jobs (default_recruiter_id);

CREATE INDEX jobs_current_job_version_idx
  ON public.jobs (current_job_version_id);

CREATE INDEX job_versions_job_published_at_idx
  ON public.job_versions (job_id, published_at DESC);

CREATE INDEX job_criteria_version_sort_order_idx
  ON public.job_criteria (job_version_id, sort_order);

CREATE INDEX job_questions_version_sort_order_idx
  ON public.job_questions (job_version_id, sort_order);

CREATE OR REPLACE FUNCTION public.validate_job_version_publication(
  p_job_version_id uuid,
  p_published_by uuid,
  p_published_at timestamptz,
  p_min_evidence_coverage_percent numeric,
  p_threshold_shortlist_min numeric,
  p_threshold_maybe_min numeric
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_total_weight numeric;
BEGIN
  PERFORM 1
    FROM public.job_versions
   WHERE id = p_job_version_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Job version does not exist: %', p_job_version_id
      USING ERRCODE = '23503';
  END IF;

  IF p_published_at IS NULL
     OR p_published_by IS NULL
     OR p_min_evidence_coverage_percent IS NULL THEN
    RAISE EXCEPTION 'Job version publication fields are incomplete: %', p_job_version_id
      USING ERRCODE = '23514';
  END IF;

  IF p_threshold_shortlist_min NOT BETWEEN 0 AND 100
     OR p_threshold_maybe_min NOT BETWEEN 0 AND 100
     OR p_min_evidence_coverage_percent NOT BETWEEN 0 AND 100 THEN
    RAISE EXCEPTION 'Job version publication thresholds must be between 0 and 100: %',
      p_job_version_id
      USING ERRCODE = '23514';
  END IF;

  IF p_threshold_maybe_min > p_threshold_shortlist_min THEN
    RAISE EXCEPTION 'Maybe threshold cannot exceed shortlist threshold: %', p_job_version_id
      USING ERRCODE = '23514';
  END IF;

  SELECT COALESCE(pg_catalog.sum(weight), 0)
    INTO v_total_weight
    FROM public.job_criteria
   WHERE job_version_id = p_job_version_id;

  IF v_total_weight <= 0 THEN
    RAISE EXCEPTION 'Published job version must have total criterion weight greater than zero: %',
      p_job_version_id
      USING ERRCODE = '23514';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_published_job_version()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.published_at IS NOT NULL
       OR NEW.published_by IS NOT NULL THEN
      RAISE EXCEPTION 'New job versions must begin as drafts: %', NEW.id
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.published_at IS NOT NULL THEN
      RAISE EXCEPTION 'Published job versions cannot be deleted: %', OLD.id
        USING ERRCODE = '55000';
    END IF;
    RETURN OLD;
  END IF;

  IF OLD.published_at IS NOT NULL THEN
    RAISE EXCEPTION 'Published job versions cannot be updated: %', OLD.id
      USING ERRCODE = '55000';
  END IF;

  IF NEW.published_at IS NOT NULL THEN
    PERFORM public.validate_job_version_publication(
      NEW.id,
      NEW.published_by,
      NEW.published_at,
      NEW.min_evidence_coverage_percent,
      NEW.threshold_shortlist_min,
      NEW.threshold_maybe_min
    );
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_published_job_child()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_job_version_id uuid;
  v_published_at timestamptz;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_job_version_id := OLD.job_version_id;
  ELSE
    v_job_version_id := NEW.job_version_id;
  END IF;

  IF TG_OP = 'UPDATE'
     AND OLD.job_version_id IS DISTINCT FROM NEW.job_version_id THEN
    RAISE EXCEPTION 'A job criterion or question cannot move between versions: %', OLD.id
      USING ERRCODE = '55000';
  END IF;

  SELECT published_at
    INTO v_published_at
    FROM public.job_versions
   WHERE id = v_job_version_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Parent job version does not exist: %', v_job_version_id
      USING ERRCODE = '23503';
  END IF;

  IF v_published_at IS NOT NULL THEN
    RAISE EXCEPTION 'Criteria and questions for published versions are immutable: %',
      v_job_version_id
      USING ERRCODE = '55000';
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_current_job_version()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_version_job_id uuid;
  v_published_at timestamptz;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD.status = 'published' AND NEW.status = 'draft' THEN
      RAISE EXCEPTION 'A published job cannot return to draft: %', NEW.id
        USING ERRCODE = '55000';
    END IF;

    IF OLD.status = 'paused' AND NEW.status = 'draft' THEN
      RAISE EXCEPTION 'A paused job cannot return to draft: %', NEW.id
        USING ERRCODE = '55000';
    END IF;
  END IF;

  IF NEW.current_job_version_id IS NOT NULL THEN
    SELECT job_id, published_at
      INTO v_version_job_id, v_published_at
      FROM public.job_versions
     WHERE id = NEW.current_job_version_id
     FOR UPDATE;

    IF NOT FOUND OR v_version_job_id <> NEW.id THEN
      RAISE EXCEPTION 'Current job version must belong to the same job: %', NEW.id
        USING ERRCODE = '23514';
    END IF;

    IF v_published_at IS NULL THEN
      RAISE EXCEPTION 'Current job version must be published: %', NEW.current_job_version_id
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW.status = 'published' AND NEW.current_job_version_id IS NULL THEN
    RAISE EXCEPTION 'A published job must have a current published version: %', NEW.id
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.publish_job_version(
  p_job_version_id uuid,
  p_actor_profile_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_job_id uuid;
  v_version_job_id uuid;
  v_published_at timestamptz;
BEGIN
  -- Read the relationship first, then lock the parent job before the target
  -- version. Child triggers lock the version row, so this order avoids a
  -- publication/child-modification lock inversion.
  SELECT job_id
    INTO v_job_id
    FROM public.job_versions
   WHERE id = p_job_version_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Job version does not exist: %', p_job_version_id
      USING ERRCODE = '23503';
  END IF;

  PERFORM 1
    FROM public.jobs
   WHERE id = v_job_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Parent job does not exist: %', v_job_id
      USING ERRCODE = '23503';
  END IF;

  SELECT job_id, published_at
    INTO v_version_job_id, v_published_at
    FROM public.job_versions
   WHERE id = p_job_version_id
   FOR UPDATE;

  IF v_version_job_id <> v_job_id THEN
    RAISE EXCEPTION 'Job version relationship changed during publication: %',
      p_job_version_id
      USING ERRCODE = '40001';
  END IF;

  IF v_published_at IS NOT NULL THEN
    RAISE EXCEPTION 'Job version is already published: %', p_job_version_id
      USING ERRCODE = '55000';
  END IF;

  PERFORM 1
    FROM public.jobs
   WHERE id = v_job_id
     AND status IN ('draft', 'published', 'paused')
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Job status does not permit publication: %', v_job_id
      USING ERRCODE = '55000';
  END IF;

  PERFORM 1
    FROM public.profiles
   WHERE id = p_actor_profile_id
     AND role = 'admin'
     AND is_active = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Only an active administrator may publish a job version: %',
      p_actor_profile_id
      USING ERRCODE = '42501';
  END IF;

  v_published_at := pg_catalog.clock_timestamp();

  UPDATE public.job_versions
     SET published_by = p_actor_profile_id,
         published_at = v_published_at,
         updated_at = v_published_at
   WHERE id = p_job_version_id;

  UPDATE public.jobs
     SET current_job_version_id = p_job_version_id,
         status = 'published',
         published_at = v_published_at,
         updated_at = v_published_at
   WHERE id = v_job_id;

  RETURN p_job_version_id;
END;
$$;

CREATE TRIGGER jobs_set_updated_at
  BEFORE UPDATE ON public.jobs
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER jobs_guard_current_job_version
  BEFORE INSERT OR UPDATE ON public.jobs
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_current_job_version();

CREATE TRIGGER job_versions_set_updated_at
  BEFORE UPDATE ON public.job_versions
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER job_versions_guard_immutability
  BEFORE INSERT OR UPDATE OR DELETE ON public.job_versions
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_published_job_version();

CREATE TRIGGER job_criteria_set_updated_at
  BEFORE UPDATE ON public.job_criteria
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER job_criteria_guard_parent_immutability
  BEFORE INSERT OR UPDATE OR DELETE ON public.job_criteria
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_published_job_child();

CREATE TRIGGER job_questions_set_updated_at
  BEFORE UPDATE ON public.job_questions
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER job_questions_guard_parent_immutability
  BEFORE INSERT OR UPDATE OR DELETE ON public.job_questions
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_published_job_child();

-- Tables are server-side objects until RLS and deliberate grants are added.
REVOKE ALL ON TABLE public.jobs FROM PUBLIC;
REVOKE ALL ON TABLE public.jobs FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.job_versions FROM PUBLIC;
REVOKE ALL ON TABLE public.job_versions FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.job_criteria FROM PUBLIC;
REVOKE ALL ON TABLE public.job_criteria FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.job_questions FROM PUBLIC;
REVOKE ALL ON TABLE public.job_questions FROM anon, authenticated, service_role;

-- Internal publication/validation helpers are not client-callable. The
-- publication RPC is deliberately available only to the server-side role.
REVOKE ALL ON FUNCTION public.validate_job_version_publication(uuid, uuid, timestamptz, numeric, numeric, numeric)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.guard_published_job_version()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.guard_published_job_child()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.guard_current_job_version()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.publish_job_version(uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.publish_job_version(uuid, uuid)
  TO service_role;

