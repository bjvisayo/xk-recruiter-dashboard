-- XK Recruiter Dashboard
-- Migration 0013: secure assessment override authorization
--
-- Human overrides remain separate from AI assessment results and
-- application statuses. Override history remains append-only.
--
-- The trusted Next.js server derives p_actor_id from
-- requireActiveProfile(). This function remains service_role-only and
-- validates the supplied profile again inside the database.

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
  v_actor_role text;
  v_actor_active boolean;
  v_application_id uuid;
  v_locked_application_id uuid;
  v_assigned_recruiter_id uuid;
  v_assessment_application_id uuid;
  v_assessment_status text;
  v_result public.assessment_overrides;
BEGIN
  IF p_actor_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated staff identity is required'
      USING ERRCODE = '42501';
  END IF;

  IF p_decision IS NULL
     OR p_decision NOT IN (
       'shortlist',
       'maybe',
       'review_for_rejection'
     ) THEN
    RAISE EXCEPTION 'Override decision is invalid'
      USING ERRCODE = '22023';
  END IF;

  IF p_reason IS NULL
     OR p_reason !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Override reason is required'
      USING ERRCODE = '22023';
  END IF;

  -- Validate and lock the actor profile before locking the application.
  SELECT p.role, p.is_active
    INTO v_actor_role, v_actor_active
    FROM public.profiles AS p
   WHERE p.id = p_actor_id
   FOR SHARE;

  IF NOT FOUND
     OR v_actor_active IS DISTINCT FROM true
     OR v_actor_role IS NULL
     OR v_actor_role NOT IN ('admin', 'recruiter') THEN
    RAISE EXCEPTION 'Only active admins or recruiters may create overrides'
      USING ERRCODE = '42501';
  END IF;

  -- The assessment/application relationship is immutable. This initial
  -- lookup obtains the application row that must be serialized.
  SELECT a.application_id
    INTO v_application_id
    FROM public.assessments AS a
   WHERE a.id = p_assessment_id;

  IF NOT FOUND THEN
    RAISE LOG
      'Assessment override lookup failed for assessment_id=%',
      p_assessment_id;

    RAISE EXCEPTION 'Assessment is not available for override'
      USING ERRCODE = '42501';
  END IF;

  -- This is the shared synchronization point with assign_application.
  SELECT app.id,
         app.assigned_recruiter_id
    INTO v_locked_application_id,
         v_assigned_recruiter_id
    FROM public.applications AS app
   WHERE app.id = v_application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE LOG
      'Assessment override application lookup failed for assessment_id=%',
      p_assessment_id;

    RAISE EXCEPTION 'Assessment is not available for override'
      USING ERRCODE = '42501';
  END IF;

  IF v_locked_application_id IS DISTINCT FROM v_application_id THEN
    RAISE LOG
      'Assessment override application relationship mismatch for assessment_id=%',
      p_assessment_id;

    RAISE EXCEPTION 'Assessment is not available for override'
      USING ERRCODE = '42501';
  END IF;

  -- Lock and re-read the assessment after the application lock.
  SELECT a.application_id,
         a.status
    INTO v_assessment_application_id,
         v_assessment_status
    FROM public.assessments AS a
   WHERE a.id = p_assessment_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE LOG
      'Assessment override lock lookup failed for assessment_id=%',
      p_assessment_id;

    RAISE EXCEPTION 'Assessment is not available for override'
      USING ERRCODE = '42501';
  END IF;

  IF v_assessment_application_id IS DISTINCT FROM v_application_id THEN
    RAISE LOG
      'Assessment override relationship changed for assessment_id=%',
      p_assessment_id;

    RAISE EXCEPTION 'Assessment is not available for override'
      USING ERRCODE = '42501';
  END IF;

  -- Recruiter ownership authorization must precede assessment eligibility.
  IF v_actor_role = 'recruiter'
     AND v_assigned_recruiter_id IS DISTINCT FROM p_actor_id THEN
    RAISE LOG
      'Assessment override ownership authorization failed for assessment_id=%',
      p_assessment_id;

    RAISE EXCEPTION 'Assessment is not available for override'
      USING ERRCODE = '42501';
  END IF;

  IF v_assessment_status IS NULL
     OR v_assessment_status NOT IN (
       'completed',
       'needs_manual_review'
     ) THEN
    RAISE EXCEPTION 'Assessment is not eligible for a human override: %',
      v_assessment_status
      USING ERRCODE = '55000';
  END IF;

  INSERT INTO public.assessment_overrides (
    assessment_id,
    application_id,
    decision,
    reason,
    decided_by
  )
  VALUES (
    p_assessment_id,
    v_application_id,
    p_decision,
    p_reason,
    p_actor_id
  )
  RETURNING * INTO v_result;

  RETURN v_result;
END;
$function$;

-- Preserve the existing trusted-server-only execution boundary.
REVOKE ALL ON FUNCTION public.create_assessment_override(
  uuid,
  text,
  text,
  uuid
)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.create_assessment_override(
  uuid,
  text,
  text,
  uuid
)
TO service_role;
