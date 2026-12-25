-- XK Recruiter Dashboard
-- Migration 0019: job creation and draft-version management
--
-- This migration adds trusted, administrator-only write operations for jobs
-- and unpublished job versions. Publishing and job status transitions remain
-- outside this migration.

CREATE OR REPLACE FUNCTION public.validate_job_draft_payload(
  p_title text,
  p_description text,
  p_requirements text,
  p_threshold_shortlist_min numeric,
  p_threshold_maybe_min numeric,
  p_min_evidence_coverage_percent numeric,
  p_criteria jsonb,
  p_questions jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_item jsonb;
  v_key text;
  v_keys text[] := ARRAY[]::text[];
  v_sort_order integer;
  v_weight numeric;
BEGIN
  IF p_title IS NULL OR pg_catalog.btrim(p_title) = ''
     OR p_description IS NULL OR pg_catalog.btrim(p_description) = ''
     OR p_requirements IS NULL OR pg_catalog.btrim(p_requirements) = '' THEN
    RAISE EXCEPTION 'Job title, description and requirements are required' USING ERRCODE = '22023';
  END IF;

  IF p_threshold_shortlist_min IS NULL
     OR p_threshold_maybe_min IS NULL
     OR p_threshold_shortlist_min NOT BETWEEN 0 AND 100
     OR p_threshold_maybe_min NOT BETWEEN 0 AND 100
     OR p_threshold_maybe_min > p_threshold_shortlist_min THEN
    RAISE EXCEPTION 'Job assessment thresholds are invalid' USING ERRCODE = '22023';
  END IF;

  IF p_min_evidence_coverage_percent IS NOT NULL
     AND p_min_evidence_coverage_percent NOT BETWEEN 0 AND 100 THEN
    RAISE EXCEPTION 'Minimum evidence coverage must be between 0 and 100' USING ERRCODE = '22023';
  END IF;

  IF p_criteria IS NULL OR pg_catalog.jsonb_typeof(p_criteria) <> 'array' THEN
    RAISE EXCEPTION 'Criteria must be a JSON array' USING ERRCODE = '22023';
  END IF;

  FOR v_item IN SELECT value FROM pg_catalog.jsonb_array_elements(p_criteria)
  LOOP
    IF pg_catalog.jsonb_typeof(v_item) <> 'object' THEN
      RAISE EXCEPTION 'Each criterion must be an object' USING ERRCODE = '22023';
    END IF;

    v_key := NULLIF(pg_catalog.btrim(v_item->>'criterion_key'), '');
    IF v_key IS NULL OR pg_catalog.char_length(v_key) > 120 THEN
      RAISE EXCEPTION 'Criterion keys are required and must be at most 120 characters' USING ERRCODE = '22023';
    END IF;
    IF v_key = ANY(v_keys) THEN
      RAISE EXCEPTION 'Criterion keys must be unique: %', v_key USING ERRCODE = '22023';
    END IF;
    v_keys := array_append(v_keys, v_key);

    IF NULLIF(pg_catalog.btrim(v_item->>'label'), '') IS NULL
       OR NULLIF(pg_catalog.btrim(v_item->>'description'), '') IS NULL THEN
      RAISE EXCEPTION 'Criterion label and description are required' USING ERRCODE = '22023';
    END IF;
    IF pg_catalog.jsonb_typeof(v_item->'weight') <> 'number' THEN
      RAISE EXCEPTION 'Criterion weight must be numeric' USING ERRCODE = '22023';
    END IF;
    v_weight := (v_item->>'weight')::numeric;
    IF v_weight < 0 THEN
      RAISE EXCEPTION 'Criterion weight cannot be negative' USING ERRCODE = '22023';
    END IF;
    IF pg_catalog.jsonb_typeof(v_item->'sort_order') <> 'number' THEN
      RAISE EXCEPTION 'Criterion sort order must be numeric' USING ERRCODE = '22023';
    END IF;
    v_sort_order := (v_item->>'sort_order')::integer;
    IF v_sort_order < 0 OR v_sort_order::numeric <> (v_item->>'sort_order')::numeric THEN
      RAISE EXCEPTION 'Criterion sort order must be a non-negative integer' USING ERRCODE = '22023';
    END IF;
    IF pg_catalog.jsonb_typeof(v_item->'is_required') <> 'boolean' THEN
      RAISE EXCEPTION 'Criterion required flag must be boolean' USING ERRCODE = '22023';
    END IF;
  END LOOP;

  v_keys := ARRAY[]::text[];
  IF p_questions IS NULL OR pg_catalog.jsonb_typeof(p_questions) <> 'array' THEN
    RAISE EXCEPTION 'Questions must be a JSON array' USING ERRCODE = '22023';
  END IF;

  FOR v_item IN SELECT value FROM pg_catalog.jsonb_array_elements(p_questions)
  LOOP
    IF pg_catalog.jsonb_typeof(v_item) <> 'object' THEN
      RAISE EXCEPTION 'Each question must be an object' USING ERRCODE = '22023';
    END IF;

    v_key := NULLIF(pg_catalog.btrim(v_item->>'question_key'), '');
    IF v_key IS NULL OR pg_catalog.char_length(v_key) > 120 THEN
      RAISE EXCEPTION 'Question keys are required and must be at most 120 characters' USING ERRCODE = '22023';
    END IF;
    IF v_key = ANY(v_keys) THEN
      RAISE EXCEPTION 'Question keys must be unique: %', v_key USING ERRCODE = '22023';
    END IF;
    v_keys := array_append(v_keys, v_key);

    IF NULLIF(pg_catalog.btrim(v_item->>'question_text'), '') IS NULL THEN
      RAISE EXCEPTION 'Question text is required' USING ERRCODE = '22023';
    END IF;
    IF v_item->>'question_type' IS NULL
       OR (v_item->>'question_type') NOT IN ('short_text', 'long_text', 'dropdown', 'yes_no') THEN
      RAISE EXCEPTION 'Question type is invalid' USING ERRCODE = '22023';
    END IF;
    IF pg_catalog.jsonb_typeof(v_item->'sort_order') <> 'number' THEN
      RAISE EXCEPTION 'Question sort order must be numeric' USING ERRCODE = '22023';
    END IF;
    v_sort_order := (v_item->>'sort_order')::integer;
    IF v_sort_order < 0 OR v_sort_order::numeric <> (v_item->>'sort_order')::numeric THEN
      RAISE EXCEPTION 'Question sort order must be a non-negative integer' USING ERRCODE = '22023';
    END IF;
    IF pg_catalog.jsonb_typeof(v_item->'is_required') <> 'boolean' THEN
      RAISE EXCEPTION 'Question required flag must be boolean' USING ERRCODE = '22023';
    END IF;
    IF (v_item->>'question_type') = 'dropdown' THEN
      IF NOT (v_item ? 'options') THEN
        RAISE EXCEPTION 'Dropdown question options must be a non-empty JSON array' USING ERRCODE = '22023';
      END IF;
      IF pg_catalog.jsonb_typeof(v_item->'options') <> 'array' THEN
        RAISE EXCEPTION 'Dropdown question options must be a non-empty JSON array' USING ERRCODE = '22023';
      END IF;
      IF pg_catalog.jsonb_array_length(v_item->'options') = 0 THEN
        RAISE EXCEPTION 'Dropdown question options must be a non-empty JSON array' USING ERRCODE = '22023';
      END IF;
      IF EXISTS (
        SELECT 1
        FROM pg_catalog.jsonb_array_elements(v_item->'options') AS option(value)
        WHERE pg_catalog.jsonb_typeof(option.value) <> 'string'
           OR pg_catalog.btrim(option.value #>> '{}') = ''
      ) THEN
        RAISE EXCEPTION 'Dropdown question options must be non-empty strings' USING ERRCODE = '22023';
      END IF;
    ELSIF v_item ? 'options'
       AND pg_catalog.jsonb_typeof(v_item->'options') <> 'null' THEN
      RAISE EXCEPTION 'Options are only valid for dropdown questions' USING ERRCODE = '22023';
    END IF;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.require_active_job_admin(p_actor_profile_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF p_actor_profile_id IS NULL
     OR NOT EXISTS (
       SELECT 1
       FROM public.profiles
       WHERE id = p_actor_profile_id
         AND role = 'admin'
         AND is_active = true
     ) THEN
    RAISE EXCEPTION 'Only an active administrator may manage jobs' USING ERRCODE = '42501';
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.validate_job_default_recruiter(p_recruiter_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF p_recruiter_id IS NOT NULL
     AND NOT EXISTS (
       SELECT 1
       FROM public.profiles
       WHERE id = p_recruiter_id
         AND role = 'recruiter'
         AND is_active = true
     ) THEN
    RAISE EXCEPTION 'Default recruiter must be an active recruiter' USING ERRCODE = '42501';
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_job_with_draft(
  p_actor_profile_id uuid,
  p_title text,
  p_department text,
  p_location text,
  p_employment_type text,
  p_default_recruiter_id uuid,
  p_description text,
  p_responsibilities text,
  p_requirements text,
  p_assessment_instructions text,
  p_threshold_shortlist_min numeric,
  p_threshold_maybe_min numeric,
  p_min_evidence_coverage_percent numeric,
  p_criteria jsonb,
  p_questions jsonb
)
RETURNS TABLE (job_id uuid, draft_version_id uuid, version_number integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_job_id uuid;
  v_version_id uuid;
BEGIN
  PERFORM public.require_active_job_admin(p_actor_profile_id);
  PERFORM public.validate_job_default_recruiter(p_default_recruiter_id);
  PERFORM public.validate_job_draft_payload(
    p_title, p_description, p_requirements, p_threshold_shortlist_min,
    p_threshold_maybe_min, p_min_evidence_coverage_percent, p_criteria, p_questions
  );

  INSERT INTO public.jobs (
    title, department, location, employment_type, status,
    default_recruiter_id, created_by
  )
  VALUES (
    pg_catalog.btrim(p_title), NULLIF(pg_catalog.btrim(p_department), ''),
    NULLIF(pg_catalog.btrim(p_location), ''), NULLIF(pg_catalog.btrim(p_employment_type), ''),
    'draft', p_default_recruiter_id, p_actor_profile_id
  )
  RETURNING id INTO v_job_id;

  INSERT INTO public.job_versions (
    job_id, version_number, title, department, location, employment_type,
    description, responsibilities, requirements, assessment_instructions,
    threshold_shortlist_min, threshold_maybe_min, min_evidence_coverage_percent
  )
  VALUES (
    v_job_id, 1, pg_catalog.btrim(p_title), NULLIF(pg_catalog.btrim(p_department), ''),
    NULLIF(pg_catalog.btrim(p_location), ''), NULLIF(pg_catalog.btrim(p_employment_type), ''),
    pg_catalog.btrim(p_description), NULLIF(pg_catalog.btrim(p_responsibilities), ''),
    pg_catalog.btrim(p_requirements), NULLIF(pg_catalog.btrim(p_assessment_instructions), ''),
    p_threshold_shortlist_min, p_threshold_maybe_min, p_min_evidence_coverage_percent
  )
  RETURNING id INTO v_version_id;

  INSERT INTO public.job_criteria (job_version_id, criterion_key, label, description, weight, sort_order, is_required)
  SELECT v_version_id, pg_catalog.btrim(item->>'criterion_key'), pg_catalog.btrim(item->>'label'),
    pg_catalog.btrim(item->>'description'), (item->>'weight')::numeric,
    (item->>'sort_order')::integer, (item->>'is_required')::boolean
  FROM pg_catalog.jsonb_array_elements(p_criteria) AS elements(item);

  INSERT INTO public.job_questions (job_version_id, question_key, question_text, question_type, options, is_required, sort_order)
  SELECT v_version_id, pg_catalog.btrim(item->>'question_key'), pg_catalog.btrim(item->>'question_text'),
    item->>'question_type', CASE WHEN item ? 'options' THEN item->'options' ELSE NULL END,
    (item->>'is_required')::boolean, (item->>'sort_order')::integer
  FROM pg_catalog.jsonb_array_elements(p_questions) AS elements(item);

  RETURN QUERY SELECT v_job_id, v_version_id, 1;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_job_draft_version(
  p_actor_profile_id uuid,
  p_job_id uuid
)
RETURNS TABLE (job_id uuid, draft_version_id uuid, version_number integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_job public.jobs%ROWTYPE;
  v_source public.job_versions%ROWTYPE;
  v_version_id uuid;
  v_next_version integer;
BEGIN
  PERFORM public.require_active_job_admin(p_actor_profile_id);

  SELECT * INTO v_job
  FROM public.jobs
  WHERE id = p_job_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Job does not exist: %', p_job_id USING ERRCODE = '23503';
  END IF;
  IF v_job.current_job_version_id IS NULL THEN
    RAISE EXCEPTION 'A job without a published version already has its initial draft' USING ERRCODE = '55000';
  END IF;
  IF v_job.status IN ('closed', 'archived') THEN
    RAISE EXCEPTION 'Closed or archived jobs cannot receive a draft version' USING ERRCODE = '55000';
  END IF;

  SELECT * INTO v_source
  FROM public.job_versions AS source_version
  WHERE source_version.id = v_job.current_job_version_id
    AND source_version.job_id = p_job_id
    AND source_version.published_at IS NOT NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The job does not have a valid current published version' USING ERRCODE = '55000';
  END IF;

  SELECT COALESCE(MAX(version_rows.version_number), 0) + 1
    INTO v_next_version
  FROM public.job_versions AS version_rows
  WHERE version_rows.job_id = p_job_id;

  INSERT INTO public.job_versions (
    job_id, version_number, title, department, location, employment_type,
    description, responsibilities, requirements, assessment_instructions,
    threshold_shortlist_min, threshold_maybe_min, min_evidence_coverage_percent,
    change_summary
  )
  VALUES (
    p_job_id, v_next_version, v_source.title, v_source.department, v_source.location,
    v_source.employment_type, v_source.description, v_source.responsibilities,
    v_source.requirements, v_source.assessment_instructions, v_source.threshold_shortlist_min,
    v_source.threshold_maybe_min, v_source.min_evidence_coverage_percent,
    'Draft created from published version ' || v_source.version_number
  )
  RETURNING id INTO v_version_id;

  INSERT INTO public.job_criteria (job_version_id, criterion_key, label, description, weight, sort_order, is_required)
  SELECT v_version_id, criterion_key, label, description, weight, sort_order, is_required
  FROM public.job_criteria
  WHERE job_version_id = v_source.id;

  INSERT INTO public.job_questions (job_version_id, question_key, question_text, question_type, options, is_required, sort_order)
  SELECT v_version_id, question_key, question_text, question_type, options, is_required, sort_order
  FROM public.job_questions
  WHERE job_version_id = v_source.id;

  RETURN QUERY SELECT p_job_id, v_version_id, v_next_version;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_job_draft_version(
  p_actor_profile_id uuid,
  p_job_version_id uuid,
  p_title text,
  p_department text,
  p_location text,
  p_employment_type text,
  p_description text,
  p_responsibilities text,
  p_requirements text,
  p_assessment_instructions text,
  p_threshold_shortlist_min numeric,
  p_threshold_maybe_min numeric,
  p_min_evidence_coverage_percent numeric,
  p_change_summary text,
  p_criteria jsonb,
  p_questions jsonb
)
RETURNS TABLE (job_id uuid, draft_version_id uuid, version_number integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_job_id uuid;
  v_job_status text;
  v_current_version_id uuid;
  v_version_number integer;
BEGIN
  PERFORM public.require_active_job_admin(p_actor_profile_id);
  PERFORM public.validate_job_draft_payload(
    p_title, p_description, p_requirements, p_threshold_shortlist_min,
    p_threshold_maybe_min, p_min_evidence_coverage_percent, p_criteria, p_questions
  );

  SELECT j.id, j.status, j.current_job_version_id
    INTO v_job_id, v_job_status, v_current_version_id
  FROM public.jobs AS j
  JOIN public.job_versions AS source_version
    ON source_version.job_id = j.id
  WHERE source_version.id = p_job_version_id
  FOR UPDATE OF j;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Job version does not exist: %', p_job_version_id USING ERRCODE = '23503';
  END IF;

  IF v_job_status IN ('closed', 'archived') THEN
    RAISE EXCEPTION 'Draft editing is not allowed for closed or archived jobs' USING ERRCODE = '55000';
  END IF;

  SELECT draft_version.version_number
    INTO v_version_number
  FROM public.job_versions AS draft_version
  WHERE draft_version.id = p_job_version_id
    AND draft_version.job_id = v_job_id
    AND draft_version.published_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Only an unpublished job version can be edited: %', p_job_version_id USING ERRCODE = '55000';
  END IF;

  UPDATE public.job_versions
  SET title = pg_catalog.btrim(p_title),
      department = NULLIF(pg_catalog.btrim(p_department), ''),
      location = NULLIF(pg_catalog.btrim(p_location), ''),
      employment_type = NULLIF(pg_catalog.btrim(p_employment_type), ''),
      description = pg_catalog.btrim(p_description),
      responsibilities = NULLIF(pg_catalog.btrim(p_responsibilities), ''),
      requirements = pg_catalog.btrim(p_requirements),
      assessment_instructions = NULLIF(pg_catalog.btrim(p_assessment_instructions), ''),
      threshold_shortlist_min = p_threshold_shortlist_min,
      threshold_maybe_min = p_threshold_maybe_min,
      min_evidence_coverage_percent = p_min_evidence_coverage_percent,
      change_summary = NULLIF(pg_catalog.btrim(p_change_summary), '')
  WHERE id = p_job_version_id;

  DELETE FROM public.job_criteria WHERE job_version_id = p_job_version_id;
  DELETE FROM public.job_questions WHERE job_version_id = p_job_version_id;

  INSERT INTO public.job_criteria (job_version_id, criterion_key, label, description, weight, sort_order, is_required)
  SELECT p_job_version_id, pg_catalog.btrim(item->>'criterion_key'), pg_catalog.btrim(item->>'label'),
    pg_catalog.btrim(item->>'description'), (item->>'weight')::numeric,
    (item->>'sort_order')::integer, (item->>'is_required')::boolean
  FROM pg_catalog.jsonb_array_elements(p_criteria) AS elements(item);

  INSERT INTO public.job_questions (job_version_id, question_key, question_text, question_type, options, is_required, sort_order)
  SELECT p_job_version_id, pg_catalog.btrim(item->>'question_key'), pg_catalog.btrim(item->>'question_text'),
    item->>'question_type', CASE WHEN item ? 'options' THEN item->'options' ELSE NULL END,
    (item->>'is_required')::boolean, (item->>'sort_order')::integer
  FROM pg_catalog.jsonb_array_elements(p_questions) AS elements(item);

  IF v_current_version_id IS NULL THEN
    UPDATE public.jobs
    SET title = pg_catalog.btrim(p_title),
        department = NULLIF(pg_catalog.btrim(p_department), ''),
        location = NULLIF(pg_catalog.btrim(p_location), ''),
        employment_type = NULLIF(pg_catalog.btrim(p_employment_type), '')
    WHERE id = v_job_id;
  END IF;

  RETURN QUERY SELECT v_job_id, p_job_version_id, v_version_number;
END;
$function$;

REVOKE ALL ON FUNCTION public.validate_job_draft_payload(text, text, text, numeric, numeric, numeric, jsonb, jsonb)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.require_active_job_admin(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.validate_job_default_recruiter(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.create_job_with_draft(uuid, text, text, text, text, uuid, text, text, text, text, numeric, numeric, numeric, jsonb, jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_job_with_draft(uuid, text, text, text, text, uuid, text, text, text, text, numeric, numeric, numeric, jsonb, jsonb)
  TO service_role;
REVOKE ALL ON FUNCTION public.create_job_draft_version(uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_job_draft_version(uuid, uuid)
  TO service_role;
REVOKE ALL ON FUNCTION public.update_job_draft_version(uuid, uuid, text, text, text, text, text, text, text, text, numeric, numeric, numeric, text, jsonb, jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_job_draft_version(uuid, uuid, text, text, text, text, text, text, text, text, numeric, numeric, numeric, text, jsonb, jsonb)
  TO service_role;
