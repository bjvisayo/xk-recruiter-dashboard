-- XK Recruiter Dashboard
-- Migration 0006: assessments and assessment overrides
--
-- This migration intentionally contains only assessments, assessment
-- overrides, their trusted persistence helpers, and supporting composite
-- uniqueness needed for relationship integrity. It does not create queues,
-- status history, audit logs, RLS policies, or Storage policies.

-- Supporting keys permit database-enforced context relationships without
-- introducing additional tables.
ALTER TABLE public.cv_versions
  ADD CONSTRAINT cv_versions_id_application_id_key
  UNIQUE (id, application_id);

ALTER TABLE public.applications
  ADD CONSTRAINT applications_id_applied_job_version_id_key
  UNIQUE (id, applied_job_version_id);

CREATE TABLE public.assessments (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  application_id uuid NOT NULL,
  cv_version_id uuid NOT NULL,
  job_version_id uuid NOT NULL,
  assessment_number integer NOT NULL,
  status text NOT NULL DEFAULT 'queued',
  provider text NOT NULL,
  model_name text NOT NULL,
  prompt_version text NOT NULL,
  output_schema_version text NOT NULL,
  threshold_shortlist_min numeric(5,2) NOT NULL,
  threshold_maybe_min numeric(5,2) NOT NULL,
  evidence_coverage_percent numeric(5,2),
  evidence_coverage_threshold_percent numeric(5,2),
  provider_overall_score numeric(5,2),
  calculated_overall_score numeric(5,2),
  provider_recommendation text,
  ai_recommendation text,
  requires_human_review boolean NOT NULL DEFAULT false,
  provider_calculated_disagreement boolean NOT NULL DEFAULT false,
  disagreement_details jsonb,
  calculation_version text,
  criterion_results jsonb,
  strengths jsonb,
  gaps jsonb,
  missing_information jsonb,
  screening_questions jsonb,
  raw_output jsonb,
  error_code text,
  error_summary text,
  started_at timestamptz,
  completed_at timestamptz,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT assessments_pkey
    PRIMARY KEY (id),
  CONSTRAINT assessments_id_application_id_key
    UNIQUE (id, application_id),
  CONSTRAINT assessments_application_number_key
    UNIQUE (application_id, assessment_number),
  CONSTRAINT assessments_application_fkey
    FOREIGN KEY (application_id)
    REFERENCES public.applications (id)
    ON DELETE RESTRICT,
  CONSTRAINT assessments_cv_application_fkey
    FOREIGN KEY (cv_version_id, application_id)
    REFERENCES public.cv_versions (id, application_id)
    ON DELETE RESTRICT,
  CONSTRAINT assessments_application_job_version_fkey
    FOREIGN KEY (application_id, job_version_id)
    REFERENCES public.applications (id, applied_job_version_id)
    ON DELETE RESTRICT,
  CONSTRAINT assessments_created_by_fkey
    FOREIGN KEY (created_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT assessments_status_check
    CHECK (status IN (
      'queued', 'processing', 'completed', 'needs_manual_review', 'failed'
    )),
  CONSTRAINT assessments_number_check
    CHECK (assessment_number > 0),
  CONSTRAINT assessments_threshold_shortlist_check
    CHECK (threshold_shortlist_min BETWEEN 0 AND 100),
  CONSTRAINT assessments_threshold_maybe_check
    CHECK (threshold_maybe_min BETWEEN 0 AND 100),
  CONSTRAINT assessments_threshold_order_check
    CHECK (threshold_maybe_min <= threshold_shortlist_min),
  CONSTRAINT assessments_coverage_check
    CHECK (
      evidence_coverage_percent IS NULL
      OR evidence_coverage_percent BETWEEN 0 AND 100
    ),
  CONSTRAINT assessments_coverage_threshold_check
    CHECK (
      evidence_coverage_threshold_percent IS NULL
      OR evidence_coverage_threshold_percent BETWEEN 0 AND 100
    ),
  CONSTRAINT assessments_provider_score_check
    CHECK (
      provider_overall_score IS NULL
      OR provider_overall_score BETWEEN 0 AND 100
    ),
  CONSTRAINT assessments_calculated_score_check
    CHECK (
      calculated_overall_score IS NULL
      OR calculated_overall_score BETWEEN 0 AND 100
    ),
  CONSTRAINT assessments_recommendation_check
    CHECK (
      ai_recommendation IS NULL
      OR ai_recommendation IN ('shortlist', 'maybe', 'review_for_rejection')
    ),
  CONSTRAINT assessments_terminal_timestamp_check
    CHECK (
      (status IN ('completed', 'needs_manual_review', 'failed')
        AND completed_at IS NOT NULL)
      OR (status IN ('queued', 'processing') AND completed_at IS NULL)
    )
);

CREATE INDEX assessments_application_created_at_idx
  ON public.assessments (application_id, created_at DESC);

CREATE INDEX assessments_status_created_at_idx
  ON public.assessments (status, created_at DESC);

CREATE INDEX assessments_cv_version_idx
  ON public.assessments (cv_version_id);

CREATE INDEX assessments_job_version_idx
  ON public.assessments (job_version_id);

CREATE TABLE public.assessment_overrides (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  assessment_id uuid NOT NULL,
  application_id uuid NOT NULL,
  decision text NOT NULL,
  reason text NOT NULL,
  decided_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT assessment_overrides_pkey
    PRIMARY KEY (id),
  CONSTRAINT assessment_overrides_assessment_application_fkey
    FOREIGN KEY (assessment_id, application_id)
    REFERENCES public.assessments (id, application_id)
    ON DELETE RESTRICT,
  CONSTRAINT assessment_overrides_decided_by_fkey
    FOREIGN KEY (decided_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT assessment_overrides_decision_check
    CHECK (decision IN ('shortlist', 'maybe', 'review_for_rejection')),
  CONSTRAINT assessment_overrides_reason_check
    CHECK (reason ~ '[^[:space:]]')
);

CREATE INDEX assessment_overrides_assessment_created_at_idx
  ON public.assessment_overrides (assessment_id, created_at DESC);

-- The creation function locks the application before reading its immutable
-- job-version configuration. The unique assessment number is allocated in
-- the same transaction and remains a final concurrency safeguard.
-- The trusted Next.js server supplies p_actor_id only after it has verified
-- the authenticated session. This function is service_role-only; the value
-- is not an authentication mechanism and is checked again against profiles.
CREATE OR REPLACE FUNCTION public.create_assessment(
  p_application_id uuid,
  p_cv_version_id uuid,
  p_provider text,
  p_model_name text,
  p_prompt_version text,
  p_output_schema_version text,
  p_actor_id uuid DEFAULT NULL
)
RETURNS public.assessments
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_application public.applications%ROWTYPE;
  v_job_version public.job_versions%ROWTYPE;
  v_next_number integer;
  v_result public.assessments;
  v_requires_review boolean;
BEGIN
  IF p_provider IS NULL OR pg_catalog.btrim(p_provider) = ''
     OR p_model_name IS NULL OR pg_catalog.btrim(p_model_name) = ''
     OR p_prompt_version IS NULL OR pg_catalog.btrim(p_prompt_version) = ''
     OR p_output_schema_version IS NULL
     OR pg_catalog.btrim(p_output_schema_version) = '' THEN
    RAISE EXCEPTION 'Assessment provider metadata is required';
  END IF;

  SELECT a.*
    INTO v_application
    FROM public.applications AS a
   WHERE a.id = p_application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id;
  END IF;

  SELECT jv.*
    INTO v_job_version
    FROM public.job_versions AS jv
   WHERE jv.id = v_application.applied_job_version_id
     AND jv.job_id = v_application.job_id
   FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application job version relationship is invalid: %',
      p_application_id;
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.cv_versions AS cv
     WHERE cv.id = p_cv_version_id
       AND cv.application_id = p_application_id
  ) THEN
    RAISE EXCEPTION 'CV version does not belong to application: %',
      p_cv_version_id;
  END IF;

  IF p_actor_id IS NOT NULL AND NOT EXISTS (
    SELECT 1
      FROM public.profiles AS p
     WHERE p.id = p_actor_id
       AND p.is_active
       AND p.role IN ('admin', 'recruiter')
  ) THEN
    RAISE EXCEPTION 'Assessment creator is not an active recruiter or admin';
  END IF;

  SELECT COALESCE(max(a.assessment_number), 0) + 1
    INTO v_next_number
    FROM public.assessments AS a
   WHERE a.application_id = p_application_id;

  v_requires_review := v_job_version.min_evidence_coverage_percent IS NULL;

  INSERT INTO public.assessments (
    application_id,
    cv_version_id,
    job_version_id,
    assessment_number,
    provider,
    model_name,
    prompt_version,
    output_schema_version,
    threshold_shortlist_min,
    threshold_maybe_min,
    evidence_coverage_threshold_percent,
    requires_human_review,
    created_by
  )
  VALUES (
    p_application_id,
    p_cv_version_id,
    v_application.applied_job_version_id,
    v_next_number,
    p_provider,
    p_model_name,
    p_prompt_version,
    p_output_schema_version,
    v_job_version.threshold_shortlist_min,
    v_job_version.threshold_maybe_min,
    v_job_version.min_evidence_coverage_percent,
    v_requires_review,
    p_actor_id
  )
  RETURNING * INTO v_result;

  RETURN v_result;
END;
$function$;

-- Persist a validated provider result and the trusted deterministic result.
-- Exact nested provider JSON validation remains in the trusted server path
-- because v1.6 deliberately does not define a replacement JSON schema here.
CREATE OR REPLACE FUNCTION public.persist_assessment_result(
  p_assessment_id uuid,
  p_raw_output jsonb,
  p_provider_overall_score numeric,
  p_provider_recommendation text,
  p_calculated_overall_score numeric,
  p_ai_recommendation text,
  p_evidence_coverage_percent numeric,
  p_calculation_version text,
  p_criterion_results jsonb,
  p_criterion_ids text[],
  p_strengths jsonb,
  p_gaps jsonb,
  p_missing_information jsonb,
  p_screening_questions jsonb,
  p_comparison_status text,
  p_disagreement_details jsonb DEFAULT NULL,
  p_requires_human_review boolean DEFAULT false
)
RETURNS public.assessments
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_assessment public.assessments;
  v_requires_review boolean := false;
  v_raw_provider_score numeric;
  v_raw_provider_recommendation text;
  v_criterion_count integer;
  v_distinct_criterion_count integer;
  v_unknown_criterion_count integer;
  v_disagreement boolean := false;
BEGIN
  SELECT a.*
    INTO v_assessment
    FROM public.assessments AS a
   WHERE a.id = p_assessment_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Assessment does not exist: %', p_assessment_id;
  END IF;

  IF p_raw_output IS NULL
     OR p_raw_output ->> 'schema_version' IS DISTINCT FROM v_assessment.output_schema_version THEN
    RAISE EXCEPTION 'Provider schema version does not match the assessment snapshot';
  END IF;

  IF v_assessment.status <> 'processing' THEN
    RAISE EXCEPTION 'Only processing assessments can receive results';
  END IF;

  IF p_raw_output IS NULL OR pg_catalog.jsonb_typeof(p_raw_output) <> 'object'
     OR NOT (p_raw_output ? 'schema_version')
     OR pg_catalog.jsonb_typeof(p_raw_output -> 'schema_version') <> 'string'
     OR pg_catalog.btrim(p_raw_output ->> 'schema_version') = ''
     OR NOT (p_raw_output ? 'criteria')
     OR pg_catalog.jsonb_typeof(p_raw_output -> 'criteria') <> 'array'
     OR NOT (p_raw_output ? 'strengths')
     OR NOT (p_raw_output ? 'gaps')
     OR NOT (p_raw_output ? 'missing_information')
     OR NOT (p_raw_output ? 'summary') THEN
    RAISE EXCEPTION 'Provider output is missing v1.6 required fields';
  END IF;

  IF NOT (p_raw_output ? 'provider_overall_score')
     OR NOT (p_raw_output ? 'provider_recommendation') THEN
    RAISE EXCEPTION 'Provider output must preserve nullable provider fields';
  END IF;

  IF pg_catalog.jsonb_typeof(p_raw_output -> 'provider_overall_score')
       NOT IN ('number', 'null')
     OR pg_catalog.jsonb_typeof(p_raw_output -> 'provider_recommendation')
       NOT IN ('string', 'null') THEN
    RAISE EXCEPTION 'Provider values have invalid types';
  END IF;

  v_raw_provider_score := NULLIF(p_raw_output ->> 'provider_overall_score', '')::numeric;
  v_raw_provider_recommendation := p_raw_output ->> 'provider_recommendation';

  IF v_raw_provider_score IS DISTINCT FROM p_provider_overall_score
     OR v_raw_provider_recommendation IS DISTINCT FROM p_provider_recommendation THEN
    RAISE EXCEPTION 'Provider columns do not match the preserved raw provider payload';
  END IF;

  IF p_provider_overall_score IS NOT NULL
     AND p_provider_overall_score NOT BETWEEN 0 AND 100 THEN
    RAISE EXCEPTION 'Provider score must be between 0 and 100';
  END IF;

  IF p_calculated_overall_score IS NOT NULL
     AND p_calculated_overall_score NOT BETWEEN 0 AND 100 THEN
    RAISE EXCEPTION 'Calculated score must be between 0 and 100';
  END IF;

  IF p_evidence_coverage_percent IS NOT NULL
     AND p_evidence_coverage_percent NOT BETWEEN 0 AND 100 THEN
    RAISE EXCEPTION 'Evidence coverage must be between 0 and 100';
  END IF;

  -- Missing or below-threshold coverage is review-gated. The trusted server
  -- separately preserves missing evidence in missing_information and never
  -- converts it into a confirmed negative result.
  IF v_assessment.evidence_coverage_threshold_percent IS NULL
     OR p_evidence_coverage_percent IS NULL
     OR p_evidence_coverage_percent < v_assessment.evidence_coverage_threshold_percent THEN
    v_requires_review := true;
  END IF;

  IF p_criterion_results IS NULL
     OR pg_catalog.jsonb_typeof(p_criterion_results) <> 'array'
     OR p_criterion_ids IS NULL
     OR cardinality(p_criterion_ids) = 0 THEN
    RAISE EXCEPTION 'Validated criterion results and criterion IDs are required';
  END IF;

  IF cardinality(p_criterion_ids) <> pg_catalog.jsonb_array_length(p_criterion_results) THEN
    RAISE EXCEPTION 'Criterion IDs do not correspond to criterion results';
  END IF;

  -- v1.6 does not define a replacement nested JSON schema. The trusted
  -- Next.js server must therefore validate each criterion result's ID,
  -- evidence_sufficient value, nullable score, evidence arrays, and its
  -- correspondence with the raw provider criteria before calling this
  -- service-role-only function. SQL independently validates the normalized
  -- ID set against the immutable job version and its cardinality above.

  SELECT cardinality(p_criterion_ids), count(DISTINCT criterion_id),
         count(*) FILTER (WHERE jc.criterion_key IS NULL)
    INTO v_criterion_count, v_distinct_criterion_count, v_unknown_criterion_count
    FROM unnest(p_criterion_ids) AS supplied(criterion_id)
    LEFT JOIN public.job_criteria AS jc
      ON jc.job_version_id = v_assessment.job_version_id
     AND jc.criterion_key = supplied.criterion_id;

  IF v_criterion_count <> v_distinct_criterion_count THEN
    RAISE EXCEPTION 'Duplicate criterion IDs are not permitted';
  END IF;

  IF v_unknown_criterion_count <> 0 THEN
    RAISE EXCEPTION 'Unknown criterion ID for immutable job version';
  END IF;

  IF p_ai_recommendation IS NULL OR p_ai_recommendation NOT IN (
    'shortlist', 'maybe', 'review_for_rejection'
  ) THEN
    RAISE EXCEPTION 'Calculated recommendation is invalid';
  END IF;

  IF p_calculation_version IS NULL
     OR p_calculation_version !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Calculation version is required';
  END IF;

  IF p_provider_recommendation IS NOT NULL
     AND p_provider_recommendation NOT IN (
       'shortlist', 'maybe', 'review_for_rejection'
     ) THEN
    RAISE EXCEPTION 'Provider recommendation is invalid provider output';
  END IF;

  IF p_comparison_status IS NULL
     OR p_comparison_status NOT IN (
    'confirmed_agreement', 'confirmed_disagreement', 'unresolved'
  ) THEN
    RAISE EXCEPTION 'Comparison status is invalid';
  END IF;

  IF p_comparison_status = 'confirmed_disagreement' THEN
    v_disagreement := true;
    v_requires_review := true;
  END IF;

  -- Missing provider values are unresolved, never agreement. The trusted
  -- server remains responsible for deciding whether a non-missing comparison
  -- is confirmed agreement, confirmed disagreement, or unresolved.
  IF p_provider_overall_score IS NULL
     OR p_provider_recommendation IS NULL
     OR p_comparison_status = 'unresolved' THEN
    v_requires_review := true;
  END IF;

  IF v_assessment.evidence_coverage_threshold_percent IS NULL THEN
    v_requires_review := true;
  END IF;

  -- This optional flag can add review, but can never clear a mandatory
  -- review condition derived above.
  IF COALESCE(p_requires_human_review, false) THEN
    v_requires_review := true;
  END IF;

  IF p_ai_recommendation = 'shortlist' AND v_requires_review THEN
    RAISE EXCEPTION 'Assessment requiring human review cannot be Shortlist';
  END IF;

  UPDATE public.assessments
     SET raw_output = p_raw_output,
         provider_overall_score = p_provider_overall_score,
         provider_recommendation = p_provider_recommendation,
         calculated_overall_score = p_calculated_overall_score,
         ai_recommendation = p_ai_recommendation,
         evidence_coverage_percent = p_evidence_coverage_percent,
         calculation_version = p_calculation_version,
         criterion_results = p_criterion_results,
         strengths = p_strengths,
         gaps = p_gaps,
         missing_information = p_missing_information,
         screening_questions = p_screening_questions,
         provider_calculated_disagreement = v_disagreement,
         disagreement_details = p_disagreement_details,
         requires_human_review = v_requires_review,
         status = 'completed',
         completed_at = pg_catalog.now()
   WHERE id = p_assessment_id
  RETURNING * INTO v_assessment;

  RETURN v_assessment;
END;
$function$;

CREATE OR REPLACE FUNCTION public.assessments_guard_update()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  IF OLD.status IN ('completed', 'needs_manual_review', 'failed') THEN
    RAISE EXCEPTION 'Terminal assessments cannot be updated: %', OLD.id;
  END IF;

  IF NEW.application_id <> OLD.application_id
     OR NEW.cv_version_id <> OLD.cv_version_id
     OR NEW.job_version_id <> OLD.job_version_id
     OR NEW.assessment_number <> OLD.assessment_number
     OR NEW.provider <> OLD.provider
     OR NEW.model_name <> OLD.model_name
     OR NEW.prompt_version <> OLD.prompt_version
     OR NEW.output_schema_version <> OLD.output_schema_version
     OR NEW.threshold_shortlist_min <> OLD.threshold_shortlist_min
     OR NEW.threshold_maybe_min <> OLD.threshold_maybe_min
     OR NEW.evidence_coverage_threshold_percent IS DISTINCT FROM OLD.evidence_coverage_threshold_percent
     OR NEW.created_by IS DISTINCT FROM OLD.created_by
     OR NEW.created_at <> OLD.created_at THEN
    RAISE EXCEPTION 'Assessment identity and provenance are immutable: %', OLD.id;
  END IF;

  IF NOT (
    (OLD.status = 'queued' AND NEW.status IN ('processing', 'needs_manual_review', 'failed'))
    OR (OLD.status = 'processing' AND NEW.status IN ('completed', 'needs_manual_review', 'failed'))
  ) THEN
    RAISE EXCEPTION 'Invalid assessment lifecycle transition: % to %',
      OLD.status, NEW.status;
  END IF;

  IF NEW.status <> 'completed'
     AND (NEW.provider_overall_score IS DISTINCT FROM OLD.provider_overall_score
       OR NEW.calculated_overall_score IS DISTINCT FROM OLD.calculated_overall_score
       OR NEW.provider_recommendation IS DISTINCT FROM OLD.provider_recommendation
       OR NEW.ai_recommendation IS DISTINCT FROM OLD.ai_recommendation
       OR NEW.evidence_coverage_percent IS DISTINCT FROM OLD.evidence_coverage_percent
       OR NEW.calculation_version IS DISTINCT FROM OLD.calculation_version
       OR NEW.criterion_results IS DISTINCT FROM OLD.criterion_results
       OR NEW.strengths IS DISTINCT FROM OLD.strengths
       OR NEW.gaps IS DISTINCT FROM OLD.gaps
       OR NEW.missing_information IS DISTINCT FROM OLD.missing_information
       OR NEW.screening_questions IS DISTINCT FROM OLD.screening_questions
       OR NEW.raw_output IS DISTINCT FROM OLD.raw_output
       OR NEW.provider_calculated_disagreement IS DISTINCT FROM OLD.provider_calculated_disagreement
       OR NEW.disagreement_details IS DISTINCT FROM OLD.disagreement_details) THEN
    RAISE EXCEPTION 'Assessment result data may change only when completing an assessment';
  END IF;

  IF NEW.status = 'processing'
     AND (NEW.error_code IS DISTINCT FROM OLD.error_code
       OR NEW.error_summary IS DISTINCT FROM OLD.error_summary
       OR NEW.requires_human_review IS DISTINCT FROM OLD.requires_human_review) THEN
    RAISE EXCEPTION 'Processing transition cannot rewrite result or review data';
  END IF;

  IF NEW.status = 'needs_manual_review' AND NOT NEW.requires_human_review THEN
    RAISE EXCEPTION 'Manual-review assessments require human review';
  END IF;

  IF NEW.status <> 'completed'
     AND NEW.status <> 'needs_manual_review'
     AND NEW.requires_human_review IS DISTINCT FROM OLD.requires_human_review THEN
    RAISE EXCEPTION 'Review state may change only when entering manual review';
  END IF;

  IF NEW.status <> 'completed'
     AND (NEW.error_code IS DISTINCT FROM OLD.error_code
       OR NEW.error_summary IS DISTINCT FROM OLD.error_summary)
     AND NEW.status NOT IN ('failed', 'needs_manual_review') THEN
    RAISE EXCEPTION 'Errors may be recorded only on terminal failure/review';
  END IF;

  IF NEW.status IN ('completed', 'needs_manual_review', 'failed') THEN
    IF NEW.completed_at IS NULL THEN
      NEW.completed_at := pg_catalog.now();
    END IF;
  ELSIF NEW.completed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Non-terminal assessments cannot have completed_at';
  END IF;

  IF OLD.status = 'queued' AND NEW.status = 'processing'
     AND NEW.started_at IS NULL THEN
    NEW.started_at := pg_catalog.now();
  END IF;

  IF OLD.status = 'processing' AND NEW.status = 'completed' THEN
    IF OLD.raw_output IS NOT NULL
       OR OLD.provider_overall_score IS NOT NULL
       OR OLD.calculated_overall_score IS NOT NULL
       OR OLD.provider_recommendation IS NOT NULL
       OR OLD.ai_recommendation IS NOT NULL
       OR OLD.criterion_results IS NOT NULL
       OR OLD.strengths IS NOT NULL
       OR OLD.gaps IS NOT NULL
       OR OLD.missing_information IS NOT NULL
       OR OLD.screening_questions IS NOT NULL
       OR OLD.calculation_version IS NOT NULL
       OR NEW.raw_output IS NULL OR NEW.calculation_version IS NULL
       OR NEW.ai_recommendation IS NULL THEN
      RAISE EXCEPTION 'Completed assessments require validated output and calculation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE TRIGGER assessments_guard_update
  BEFORE UPDATE ON public.assessments
  FOR EACH ROW
  EXECUTE FUNCTION public.assessments_guard_update();

-- This is the only trusted lifecycle entry point. The caller must be the
-- trusted server role; it may not skip the transition trigger or alter result
-- fields while moving an assessment to a terminal state.
CREATE OR REPLACE FUNCTION public.transition_assessment(
  p_assessment_id uuid,
  p_target_status text,
  p_error_code text DEFAULT NULL,
  p_error_summary text DEFAULT NULL
)
RETURNS public.assessments
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_assessment public.assessments;
BEGIN
  SELECT a.*
    INTO v_assessment
    FROM public.assessments AS a
   WHERE a.id = p_assessment_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Assessment does not exist: %', p_assessment_id;
  END IF;

  IF v_assessment.status IN ('completed', 'needs_manual_review', 'failed') THEN
    RAISE EXCEPTION 'Terminal assessments cannot transition: %', p_assessment_id;
  END IF;

  IF p_target_status NOT IN ('processing', 'completed', 'needs_manual_review', 'failed')
     OR (v_assessment.status = 'queued'
       AND p_target_status NOT IN ('processing', 'needs_manual_review', 'failed'))
     OR (v_assessment.status = 'processing'
       AND p_target_status NOT IN ('completed', 'needs_manual_review', 'failed')) THEN
    RAISE EXCEPTION 'Invalid assessment lifecycle transition: % to %',
      v_assessment.status, p_target_status;
  END IF;

  IF p_target_status = 'completed' THEN
    RAISE EXCEPTION 'Completed assessments require persist_assessment_result';
  END IF;

  UPDATE public.assessments
     SET status = p_target_status,
         started_at = CASE
           WHEN p_target_status = 'processing' THEN COALESCE(started_at, pg_catalog.now())
           ELSE started_at
         END,
         completed_at = CASE
           WHEN p_target_status IN ('needs_manual_review', 'failed') THEN pg_catalog.now()
           ELSE NULL
         END,
         error_code = CASE
           WHEN p_target_status IN ('needs_manual_review', 'failed') THEN p_error_code
           ELSE error_code
         END,
         error_summary = CASE
           WHEN p_target_status IN ('needs_manual_review', 'failed') THEN p_error_summary
           ELSE error_summary
         END,
         requires_human_review = CASE
           WHEN p_target_status = 'needs_manual_review' THEN true
           ELSE requires_human_review
         END
   WHERE id = p_assessment_id
  RETURNING * INTO v_assessment;

  RETURN v_assessment;
END;
$function$;

CREATE OR REPLACE FUNCTION public.assessments_prevent_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  RAISE EXCEPTION 'Assessments are permanent historical records: %', OLD.id;
END;
$function$;

CREATE TRIGGER assessments_prevent_delete
  BEFORE DELETE ON public.assessments
  FOR EACH ROW
  EXECUTE FUNCTION public.assessments_prevent_delete();

-- p_actor_id is accepted only from the trusted Next.js server after it has
-- derived and verified the authenticated session identity. Browser callers
-- have no EXECUTE privilege and cannot use this value as authentication.
CREATE OR REPLACE FUNCTION public.create_assessment_override(
  p_assessment_id uuid,
  p_decision text,
  p_reason text,
  p_actor_id uuid
)
RETURNS public.assessment_overrides
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_application_id uuid;
  v_result public.assessment_overrides;
BEGIN
  IF p_actor_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated staff identity is required';
  END IF;

  IF p_decision NOT IN ('shortlist', 'maybe', 'review_for_rejection') THEN
    RAISE EXCEPTION 'Override decision is invalid';
  END IF;

  IF p_reason IS NULL OR p_reason !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Override reason is required';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.profiles AS p
     WHERE p.id = p_actor_id
       AND p.is_active
       AND p.role IN ('admin', 'recruiter')
  ) THEN
    RAISE EXCEPTION 'Only active admins or recruiters may create overrides';
  END IF;

  SELECT a.application_id
    INTO v_application_id
    FROM public.assessments AS a
   WHERE a.id = p_assessment_id
   FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Assessment does not exist: %', p_assessment_id;
  END IF;

  INSERT INTO public.assessment_overrides (
    assessment_id, application_id, decision, reason, decided_by
  )
  VALUES (
    p_assessment_id, v_application_id, p_decision, p_reason, p_actor_id
  )
  RETURNING * INTO v_result;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.assessment_overrides_prevent_change()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  RAISE EXCEPTION 'Assessment overrides are append-only';
END;
$function$;

CREATE TRIGGER assessment_overrides_prevent_update
  BEFORE UPDATE ON public.assessment_overrides
  FOR EACH ROW
  EXECUTE FUNCTION public.assessment_overrides_prevent_change();

CREATE TRIGGER assessment_overrides_prevent_delete
  BEFORE DELETE ON public.assessment_overrides
  FOR EACH ROW
  EXECUTE FUNCTION public.assessment_overrides_prevent_change();

-- Tables are accessed through the trusted functions only. The later
-- controlled-access task may grant narrower privileges as appropriate.
REVOKE ALL ON TABLE public.assessments FROM PUBLIC;
REVOKE ALL ON TABLE public.assessments FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.assessment_overrides FROM PUBLIC;
REVOKE ALL ON TABLE public.assessment_overrides FROM anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.create_assessment(
  uuid, uuid, text, text, text, text, uuid
) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_assessment(
  uuid, uuid, text, text, text, text, uuid
) TO service_role;

REVOKE ALL ON FUNCTION public.persist_assessment_result(
  uuid, jsonb, numeric, text, numeric, text, numeric, text, jsonb, text[],
  jsonb, jsonb, jsonb, jsonb, text, jsonb, boolean
) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.persist_assessment_result(
  uuid, jsonb, numeric, text, numeric, text, numeric, text, jsonb, text[],
  jsonb, jsonb, jsonb, jsonb, text, jsonb, boolean
) TO service_role;

REVOKE ALL ON FUNCTION public.transition_assessment(uuid, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.transition_assessment(uuid, text, text, text)
  TO service_role;

REVOKE ALL ON FUNCTION public.create_assessment_override(uuid, text, text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_assessment_override(uuid, text, text, uuid)
  TO service_role;

REVOKE ALL ON FUNCTION public.assessments_guard_update()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.assessments_prevent_delete()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.assessment_overrides_prevent_change()
  FROM PUBLIC, anon, authenticated, service_role;

