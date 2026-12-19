-- XK Recruiter Dashboard
-- Migration 0016: assessment override request idempotency

ALTER TABLE public.assessment_overrides
  ADD COLUMN idempotency_key uuid NOT NULL
    DEFAULT pg_catalog.gen_random_uuid();

ALTER TABLE public.assessment_overrides
  ADD CONSTRAINT assessment_overrides_idempotency_key_key UNIQUE (idempotency_key);

CREATE OR REPLACE FUNCTION public.create_assessment_override(
  p_assessment_id uuid,
  p_decision text,
  p_reason text,
  p_actor_id uuid,
  p_idempotency_key uuid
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
  v_existing public.assessment_overrides;
BEGIN
  IF p_actor_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated staff identity is required' USING ERRCODE = '42501';
  END IF;
  IF p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'Assessment override request key is required' USING ERRCODE = '22023';
  END IF;
  IF p_decision IS NULL OR p_decision NOT IN ('shortlist', 'maybe', 'review_for_rejection') THEN
    RAISE EXCEPTION 'Override decision is invalid' USING ERRCODE = '22023';
  END IF;
  IF p_reason IS NULL OR p_reason !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Override reason is required' USING ERRCODE = '22023';
  END IF;

  -- Preserve authentication, active-profile and role validation.
  SELECT p.role, p.is_active INTO v_actor_role, v_actor_active
    FROM public.profiles AS p WHERE p.id = p_actor_id FOR SHARE;
  IF NOT FOUND OR v_actor_active IS DISTINCT FROM true OR v_actor_role IS NULL
     OR v_actor_role NOT IN ('admin', 'recruiter') THEN
    RAISE EXCEPTION 'Only active admins or recruiters may create overrides' USING ERRCODE = '42501';
  END IF;

  -- Resolve the immutable assessment/application relationship before replaying
  -- a key. The caller never supplies an application ID to this function.
  SELECT a.application_id INTO v_application_id
    FROM public.assessments AS a WHERE a.id = p_assessment_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Assessment is not available for override' USING ERRCODE = '42501';
  END IF;

  -- A successful retry must not be blocked by later assignment or assessment
  -- state changes. Replay only the exact row created by this active actor;
  -- otherwise fail without revealing another actor's override.
  SELECT * INTO v_existing
    FROM public.assessment_overrides AS override
   WHERE override.idempotency_key = p_idempotency_key;
  IF FOUND THEN
    IF v_existing.decided_by IS DISTINCT FROM p_actor_id THEN
      RAISE EXCEPTION 'Assessment override request is not authorized'
        USING ERRCODE = '42501';
    END IF;
    IF v_existing.assessment_id IS DISTINCT FROM p_assessment_id
       OR v_existing.application_id IS DISTINCT FROM v_application_id
       OR v_existing.decision IS DISTINCT FROM p_decision
       OR v_existing.reason IS DISTINCT FROM p_reason THEN
      RAISE EXCEPTION 'Assessment override request key is already used for a different submission'
        USING ERRCODE = '22023';
    END IF;
    RETURN v_existing;
  END IF;

  -- Serialize with assignment changes, then re-read the assessment under lock.
  SELECT app.id, app.assigned_recruiter_id INTO v_locked_application_id, v_assigned_recruiter_id
    FROM public.applications AS app WHERE app.id = v_application_id FOR UPDATE;
  IF NOT FOUND OR v_locked_application_id IS DISTINCT FROM v_application_id THEN
    RAISE EXCEPTION 'Assessment is not available for override' USING ERRCODE = '42501';
  END IF;

  SELECT a.application_id, a.status INTO v_assessment_application_id, v_assessment_status
    FROM public.assessments AS a WHERE a.id = p_assessment_id FOR UPDATE;
  IF NOT FOUND OR v_assessment_application_id IS DISTINCT FROM v_application_id THEN
    RAISE EXCEPTION 'Assessment is not available for override' USING ERRCODE = '42501';
  END IF;
  IF v_actor_role = 'recruiter' AND v_assigned_recruiter_id IS DISTINCT FROM p_actor_id THEN
    RAISE EXCEPTION 'Assessment is not available for override' USING ERRCODE = '42501';
  END IF;
  IF v_assessment_status IS NULL OR v_assessment_status NOT IN ('completed', 'needs_manual_review') THEN
    RAISE EXCEPTION 'Assessment is not eligible for a human override: %', v_assessment_status USING ERRCODE = '55000';
  END IF;

  -- The unique index makes this safe under concurrent requests. DO NOTHING
  -- waits for a competing insert; the existing row is checked and returned.
  INSERT INTO public.assessment_overrides
    (assessment_id, application_id, decision, reason, decided_by, idempotency_key)
  VALUES (p_assessment_id, v_application_id, p_decision, p_reason, p_actor_id, p_idempotency_key)
  ON CONFLICT (idempotency_key) DO NOTHING
  RETURNING * INTO v_result;
  IF FOUND THEN RETURN v_result; END IF;

  SELECT * INTO v_existing FROM public.assessment_overrides AS override
   WHERE override.idempotency_key = p_idempotency_key;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Assessment override request key is already used for a different submission'
      USING ERRCODE = '22023';
  END IF;
  IF v_existing.decided_by IS DISTINCT FROM p_actor_id THEN
    RAISE EXCEPTION 'Assessment override request is not authorized'
      USING ERRCODE = '42501';
  END IF;
  IF v_existing.assessment_id IS DISTINCT FROM p_assessment_id
     OR v_existing.application_id IS DISTINCT FROM v_application_id
     OR v_existing.decision IS DISTINCT FROM p_decision
     OR v_existing.reason IS DISTINCT FROM p_reason THEN
    RAISE EXCEPTION 'Assessment override request key is already used for a different submission'
      USING ERRCODE = '22023';
  END IF;
  RETURN v_existing;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_assessment_override(uuid, text, text, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_assessment_override(uuid, text, text, uuid, uuid)
  TO service_role;
