-- XK Recruiter Dashboard
-- Migration 0014: extend application assessment history read projection
--
-- The return shape changes, so PostgreSQL requires this function to be
-- dropped and recreated. The temporary metadata table preserves the existing
-- owner and comment across that recreation.

CREATE TEMP TABLE _read_dashboard_application_metadata ON COMMIT DROP AS
SELECT
  pg_catalog.pg_get_userbyid(p.proowner) AS owner_name,
  pg_catalog.obj_description(p.oid, 'pg_proc') AS function_comment
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.oid = pg_catalog.to_regprocedure(
    'public.read_dashboard_application(uuid,uuid)'
);

DROP FUNCTION public.read_dashboard_application(uuid, uuid);

CREATE FUNCTION public.read_dashboard_application(
  p_actor_profile_id uuid,
  p_application_id uuid
)
RETURNS TABLE (
  application_id uuid,
  application_ref text,
  status text,
  source text,
  source_details text,
  created_at timestamptz,
  updated_at timestamptz,
  withdrawal_reason text,
  withdrawn_at timestamptz,
  candidate jsonb,
  job jsonb,
  assigned_recruiter jsonb,
  latest_assessment jsonb,
  status_history jsonb,
  assignment_history jsonb,
  assessment_history jsonb
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor_role text;
  v_actor_active boolean;
BEGIN
  SELECT p.role, p.is_active
    INTO v_actor_role, v_actor_active
    FROM public.profiles AS p
   WHERE p.id = p_actor_profile_id
   FOR SHARE;

  IF p_actor_profile_id IS NULL
     OR NOT FOUND
     OR v_actor_active IS DISTINCT FROM true
     OR v_actor_role IS NULL
     OR v_actor_role NOT IN ('admin', 'recruiter') THEN
    RAISE EXCEPTION 'Application detail actor is not authorized'
      USING ERRCODE = '42501';
  END IF;

  IF p_application_id IS NULL THEN
    RAISE EXCEPTION 'Application ID is required'
      USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
  SELECT
    a.id::uuid,
    a.application_ref::text,
    a.status::text,
    a.source::text,
    a.source_details::text,
    a.created_at::timestamptz,
    a.updated_at::timestamptz,
    a.withdrawal_reason::text,
    a.withdrawn_at::timestamptz,
    pg_catalog.jsonb_build_object(
      'id', c.id,
      'first_name', c.first_name,
      'last_name', c.last_name,
      'email', c.email,
      'phone', c.phone,
      'location', c.location,
      'linkedin_url', c.linkedin_url,
      'portfolio_url', c.portfolio_url,
      'professional_summary', c.professional_summary
    )::jsonb,
    pg_catalog.jsonb_build_object(
      'id', j.id,
      'job_ref', j.job_ref,
      'title', j.title,
      'department', j.department,
      'location', j.location,
      'employment_type', j.employment_type,
      'applied_job_version_id', a.applied_job_version_id,
      'applied_job_version_number', av.version_number,
      'description', av.description,
      'responsibilities', av.responsibilities,
      'requirements', av.requirements
    )::jsonb,
    CASE
      WHEN r.id IS NULL THEN NULL::jsonb
      ELSE pg_catalog.jsonb_build_object(
        'id', r.id,
        'full_name', r.full_name,
        'email', r.email
      )::jsonb
    END,
    (
      SELECT pg_catalog.jsonb_build_object(
        'id', latest.id,
        'status', latest.status,
        'provider', latest.provider,
        'model_name', latest.model_name,
        'calculated_overall_score', latest.calculated_overall_score,
        'ai_recommendation', latest.ai_recommendation,
        'requires_human_review', latest.requires_human_review,
        'provider_calculated_disagreement', latest.provider_calculated_disagreement,
        'evidence_coverage_percent', latest.evidence_coverage_percent,
        'completed_at', latest.completed_at
      )::jsonb
      FROM public.assessments AS latest
      WHERE latest.application_id = a.id
      ORDER BY latest.created_at DESC, latest.id DESC
      LIMIT 1
    ),
    COALESCE(
      (
        SELECT pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'id', h.id,
            'previous_status', h.previous_status,
            'new_status', h.new_status,
            'changed_by', h.changed_by,
            'change_reason', h.change_reason,
            'created_at', h.created_at
          ) ORDER BY h.created_at ASC, h.id ASC
        )::jsonb
        FROM public.application_status_history AS h
        WHERE h.application_id = a.id
      ),
      '[]'::jsonb
    ),
    COALESCE(
      (
        SELECT pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'id', h.id,
            'previous_recruiter_id', h.previous_recruiter_id,
            'new_recruiter_id', h.new_recruiter_id,
            'changed_by', h.changed_by,
            'reason', h.reason,
            'created_at', h.created_at
          ) ORDER BY h.created_at ASC, h.id ASC
        )::jsonb
        FROM public.assignment_history AS h
        WHERE h.application_id = a.id
      ),
      '[]'::jsonb
    ),
    COALESCE(
      (
        SELECT pg_catalog.jsonb_agg(
          assessment_row.payload
          ORDER BY assessment_row.created_at DESC, assessment_row.id DESC
        )::jsonb
        FROM (
          SELECT
            ass.id,
            ass.created_at,
            pg_catalog.jsonb_build_object(
              'id', ass.id,
              'application_id', ass.application_id,
              'cv_version_id', ass.cv_version_id,
              'job_version_id', ass.job_version_id,
              'assessment_number', ass.assessment_number,
              'status', ass.status,
              'provider', ass.provider,
              'model_name', ass.model_name,
              'calculated_overall_score', ass.calculated_overall_score,
              'ai_recommendation', ass.ai_recommendation,
              'requires_human_review', ass.requires_human_review,
              'provider_calculated_disagreement', ass.provider_calculated_disagreement,
              'started_at', ass.started_at,
              'completed_at', ass.completed_at,
              'created_at', ass.created_at,
              'overrides', COALESCE(
                (
                  SELECT pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                      'id', override.id,
                      'assessment_id', override.assessment_id,
                      'application_id', override.application_id,
                      'decision', override.decision,
                      'reason', override.reason,
                      'decided_by', override.decided_by,
                      'decided_by_full_name', staff.full_name,
                      'created_at', override.created_at
                    ) ORDER BY override.created_at DESC, override.id DESC
                  )::jsonb
                  FROM public.assessment_overrides AS override
                  JOIN public.profiles AS staff ON staff.id = override.decided_by
                  WHERE override.assessment_id = ass.id
                    AND override.application_id = a.id
                ),
                '[]'::jsonb
              )
            )::jsonb AS payload
          FROM public.assessments AS ass
          WHERE ass.application_id = a.id
        ) AS assessment_row
      ),
      '[]'::jsonb
    )
  FROM public.applications AS a
  JOIN public.candidates AS c
    ON c.id = a.candidate_id
  JOIN public.jobs AS j
    ON j.id = a.job_id
  JOIN public.job_versions AS av
    ON av.id = a.applied_job_version_id
   AND av.job_id = a.job_id
  LEFT JOIN public.profiles AS r
    ON r.id = a.assigned_recruiter_id
  WHERE a.id = p_application_id
    AND (v_actor_role = 'admin' OR a.assigned_recruiter_id = p_actor_profile_id);
END;
$function$;

DO $function$
DECLARE
  v_owner_name text;
  v_function_comment text;
BEGIN
  SELECT owner_name, function_comment
    INTO v_owner_name, v_function_comment
    FROM _read_dashboard_application_metadata;

  IF v_owner_name IS NULL THEN
    RAISE EXCEPTION 'Existing read_dashboard_application function metadata was not found';
  END IF;

  EXECUTE pg_catalog.format(
    'ALTER FUNCTION public.read_dashboard_application(uuid, uuid) OWNER TO %I',
    v_owner_name
  );

  IF v_function_comment IS NOT NULL THEN
    EXECUTE pg_catalog.format(
      'COMMENT ON FUNCTION public.read_dashboard_application(uuid, uuid) IS %L',
      v_function_comment
    );
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.read_dashboard_application(uuid, uuid)
  FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.read_dashboard_application(uuid, uuid)
  TO service_role;
