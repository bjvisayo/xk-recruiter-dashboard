-- XK Recruiter Dashboard
-- Migration 0012: dashboard metrics and read RPCs
--
-- Read-only application-facing RPC layer.
-- No direct table grants are introduced.

CREATE OR REPLACE FUNCTION public.read_dashboard_metrics(p_actor_profile_id uuid)
RETURNS TABLE (total_applications bigint, applications_awaiting_screening bigint, completed_ai_assessments bigint, shortlisted_applications bigint, applications_awaiting_human_review bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_actor_role text; v_actor_active boolean;
BEGIN
  SELECT p.role, p.is_active INTO v_actor_role, v_actor_active FROM public.profiles AS p WHERE p.id = p_actor_profile_id FOR SHARE;
  IF p_actor_profile_id IS NULL OR NOT FOUND OR v_actor_active IS DISTINCT FROM true OR v_actor_role IS NULL OR v_actor_role NOT IN ('admin','recruiter') THEN RAISE EXCEPTION 'Dashboard metrics actor is not authorized' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  WITH scoped_applications AS (SELECT a.id, a.status FROM public.applications AS a WHERE v_actor_role = 'admin' OR a.assigned_recruiter_id = p_actor_profile_id),
  latest_assessments AS (SELECT DISTINCT ON (ass.application_id) ass.application_id, ass.status, ass.requires_human_review FROM public.assessments AS ass JOIN scoped_applications AS sa ON sa.id = ass.application_id ORDER BY ass.application_id, ass.created_at DESC, ass.id DESC)
  SELECT (SELECT count(*)::bigint FROM scoped_applications), (SELECT count(*)::bigint FROM scoped_applications WHERE status = 'new'), (SELECT count(*)::bigint FROM public.assessments AS ass JOIN scoped_applications AS sa ON sa.id = ass.application_id WHERE ass.status = 'completed'), (SELECT count(*)::bigint FROM scoped_applications WHERE status = 'shortlisted'), (SELECT count(*)::bigint FROM latest_assessments WHERE status = 'needs_manual_review' OR (status = 'completed' AND requires_human_review IS TRUE));
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_dashboard_jobs(p_actor_profile_id uuid, p_status text DEFAULT NULL, p_search text DEFAULT NULL, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
RETURNS TABLE (job_id uuid, job_ref text, title text, department text, location text, employment_type text, status text, default_recruiter_id uuid, default_recruiter_name text, current_job_version_id uuid, current_job_version_number integer, current_job_version_published_at timestamptz, application_count bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_actor_role text; v_actor_active boolean;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Job list limit must be between 1 and 100' USING ERRCODE = '22023'; END IF;
  IF p_offset IS NULL OR p_offset < 0 THEN RAISE EXCEPTION 'Job list offset cannot be negative' USING ERRCODE = '22023'; END IF;
  IF p_status IS NOT NULL AND p_status NOT IN ('draft','published','paused','closed','archived') THEN RAISE EXCEPTION 'Job status filter is invalid' USING ERRCODE = '22023'; END IF;
  SELECT p.role, p.is_active INTO v_actor_role, v_actor_active FROM public.profiles AS p WHERE p.id = p_actor_profile_id FOR SHARE;
  IF p_actor_profile_id IS NULL OR NOT FOUND OR v_actor_active IS DISTINCT FROM true OR v_actor_role IS NULL OR v_actor_role NOT IN ('admin','recruiter') THEN RAISE EXCEPTION 'Job list actor is not authorized' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT j.id::uuid, j.job_ref::text, j.title::text, j.department::text, j.location::text, j.employment_type::text, j.status::text, j.default_recruiter_id::uuid, dr.full_name::text, j.current_job_version_id::uuid, cv.version_number::integer, cv.published_at::timestamptz, count(a.id)::bigint
  FROM public.jobs AS j
  LEFT JOIN public.profiles AS dr ON dr.id = j.default_recruiter_id
  LEFT JOIN public.job_versions AS cv ON cv.id = j.current_job_version_id
  LEFT JOIN public.applications AS a ON a.job_id = j.id AND (v_actor_role = 'admin' OR a.assigned_recruiter_id = p_actor_profile_id)
  WHERE (v_actor_role = 'admin' OR j.default_recruiter_id = p_actor_profile_id OR EXISTS (SELECT 1 FROM public.applications AS assigned_application WHERE assigned_application.job_id = j.id AND assigned_application.assigned_recruiter_id = p_actor_profile_id))
    AND (p_status IS NULL OR j.status = p_status)
    AND (p_search IS NULL OR pg_catalog.btrim(p_search) = '' OR lower(j.title) LIKE '%' || lower(pg_catalog.btrim(p_search)) || '%' OR lower(j.job_ref) LIKE '%' || lower(pg_catalog.btrim(p_search)) || '%')
  GROUP BY j.id, j.job_ref, j.title, j.department, j.location, j.employment_type, j.status, j.default_recruiter_id, dr.full_name, j.current_job_version_id, cv.version_number, cv.published_at, j.created_at
  ORDER BY j.created_at DESC, j.id DESC LIMIT p_limit OFFSET p_offset;
END;
$function$;

CREATE OR REPLACE FUNCTION public.read_dashboard_job(p_actor_profile_id uuid, p_job_id uuid)
RETURNS TABLE (job_id uuid, job_ref text, title text, department text, location text, employment_type text, status text, default_recruiter_id uuid, default_recruiter_name text, current_job_version jsonb, draft_versions jsonb, application_count bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_actor_role text; v_actor_active boolean;
BEGIN
  SELECT p.role, p.is_active INTO v_actor_role, v_actor_active FROM public.profiles AS p WHERE p.id = p_actor_profile_id FOR SHARE;
  IF p_actor_profile_id IS NULL OR NOT FOUND OR v_actor_active IS DISTINCT FROM true OR v_actor_role IS NULL OR v_actor_role NOT IN ('admin','recruiter') THEN RAISE EXCEPTION 'Job detail actor is not authorized' USING ERRCODE = '42501'; END IF;
  IF p_job_id IS NULL THEN RAISE EXCEPTION 'Job ID is required' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  SELECT j.id::uuid, j.job_ref::text, j.title::text, j.department::text, j.location::text, j.employment_type::text, j.status::text, j.default_recruiter_id::uuid, dr.full_name::text,
    CASE WHEN cv.id IS NULL THEN NULL::jsonb ELSE pg_catalog.jsonb_build_object('id',cv.id,'version_number',cv.version_number,'title',cv.title,'department',cv.department,'location',cv.location,'employment_type',cv.employment_type,'description',cv.description,'responsibilities',cv.responsibilities,'requirements',cv.requirements,'assessment_instructions',cv.assessment_instructions,'threshold_shortlist_min',cv.threshold_shortlist_min,'threshold_maybe_min',cv.threshold_maybe_min,'min_evidence_coverage_percent',cv.min_evidence_coverage_percent,'published_by',cv.published_by,'published_at',cv.published_at,'change_summary',cv.change_summary,'criteria',COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id',jc.id,'criterion_key',jc.criterion_key,'label',jc.label,'description',jc.description,'weight',jc.weight,'sort_order',jc.sort_order,'is_required',jc.is_required) ORDER BY jc.sort_order,jc.id) FROM public.job_criteria AS jc WHERE jc.job_version_id=cv.id),'[]'::jsonb),'questions',COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id',jq.id,'question_key',jq.question_key,'question_text',jq.question_text,'question_type',jq.question_type,'options',jq.options,'is_required',jq.is_required,'sort_order',jq.sort_order) ORDER BY jq.sort_order,jq.id) FROM public.job_questions AS jq WHERE jq.job_version_id=cv.id),'[]'::jsonb))::jsonb END,
    CASE WHEN v_actor_role = 'admin' THEN COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id',dv.id,'version_number',dv.version_number,'title',dv.title,'department',dv.department,'location',dv.location,'employment_type',dv.employment_type,'description',dv.description,'responsibilities',dv.responsibilities,'requirements',dv.requirements,'assessment_instructions',dv.assessment_instructions,'threshold_shortlist_min',dv.threshold_shortlist_min,'threshold_maybe_min',dv.threshold_maybe_min,'min_evidence_coverage_percent',dv.min_evidence_coverage_percent,'change_summary',dv.change_summary,'created_at',dv.created_at,'updated_at',dv.updated_at,'criteria',COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id',dc.id,'criterion_key',dc.criterion_key,'label',dc.label,'description',dc.description,'weight',dc.weight,'sort_order',dc.sort_order,'is_required',dc.is_required) ORDER BY dc.sort_order,dc.id) FROM public.job_criteria AS dc WHERE dc.job_version_id=dv.id),'[]'::jsonb),'questions',COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id',dq.id,'question_key',dq.question_key,'question_text',dq.question_text,'question_type',dq.question_type,'options',dq.options,'is_required',dq.is_required,'sort_order',dq.sort_order) ORDER BY dq.sort_order,dq.id) FROM public.job_questions AS dq WHERE dq.job_version_id=dv.id),'[]'::jsonb)) ORDER BY dv.version_number DESC,dv.id) FROM public.job_versions AS dv WHERE dv.job_id=j.id AND dv.published_at IS NULL),'[]'::jsonb) ELSE '[]'::jsonb END::jsonb,
    (SELECT count(*)::bigint FROM public.applications AS a WHERE a.job_id=j.id AND (v_actor_role='admin' OR a.assigned_recruiter_id=p_actor_profile_id))
  FROM public.jobs AS j LEFT JOIN public.profiles AS dr ON dr.id=j.default_recruiter_id LEFT JOIN public.job_versions AS cv ON cv.id=j.current_job_version_id
  WHERE j.id=p_job_id AND (v_actor_role='admin' OR j.default_recruiter_id=p_actor_profile_id OR EXISTS (SELECT 1 FROM public.applications AS assigned_application WHERE assigned_application.job_id=j.id AND assigned_application.assigned_recruiter_id=p_actor_profile_id));
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_dashboard_applications(p_actor_profile_id uuid, p_status text DEFAULT NULL, p_job_id uuid DEFAULT NULL, p_search text DEFAULT NULL, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
RETURNS TABLE (application_id uuid, application_ref text, candidate_id uuid, candidate_first_name text, candidate_last_name text, candidate_email text, job_id uuid, job_ref text, job_title text, assigned_recruiter_id uuid, assigned_recruiter_name text, status text, source text, created_at timestamptz, latest_assessment_status text, latest_assessment_recommendation text, latest_calculated_score numeric, latest_requires_human_review boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_actor_role text; v_actor_active boolean;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Application list limit must be between 1 and 100' USING ERRCODE = '22023'; END IF;
  IF p_offset IS NULL OR p_offset < 0 THEN RAISE EXCEPTION 'Application list offset cannot be negative' USING ERRCODE = '22023'; END IF;
  SELECT p.role,p.is_active INTO v_actor_role,v_actor_active FROM public.profiles AS p WHERE p.id=p_actor_profile_id FOR SHARE;
  IF p_actor_profile_id IS NULL OR NOT FOUND OR v_actor_active IS DISTINCT FROM true OR v_actor_role IS NULL OR v_actor_role NOT IN ('admin','recruiter') THEN RAISE EXCEPTION 'Application list actor is not authorized' USING ERRCODE = '42501'; END IF;
  IF p_status IS NOT NULL AND p_status NOT IN ('new','screening','shortlisted','interview_scheduled','interviewed','hired','rejected','on_hold','withdrawn') THEN RAISE EXCEPTION 'Application status filter is invalid' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  SELECT a.id::uuid,a.application_ref::text,c.id::uuid,c.first_name::text,c.last_name::text,c.email::text,j.id::uuid,j.job_ref::text,j.title::text,a.assigned_recruiter_id::uuid,r.full_name::text,a.status::text,a.source::text,a.created_at::timestamptz,latest.status::text,latest.ai_recommendation::text,latest.calculated_overall_score::numeric,latest.requires_human_review::boolean
  FROM public.applications AS a JOIN public.candidates AS c ON c.id=a.candidate_id JOIN public.jobs AS j ON j.id=a.job_id LEFT JOIN public.profiles AS r ON r.id=a.assigned_recruiter_id LEFT JOIN LATERAL (SELECT ass.status,ass.ai_recommendation,ass.calculated_overall_score,ass.requires_human_review FROM public.assessments AS ass WHERE ass.application_id=a.id ORDER BY ass.created_at DESC,ass.id DESC LIMIT 1) AS latest ON true
  WHERE (v_actor_role='admin' OR a.assigned_recruiter_id=p_actor_profile_id) AND (p_status IS NULL OR a.status=p_status) AND (p_job_id IS NULL OR a.job_id=p_job_id) AND (p_search IS NULL OR pg_catalog.btrim(p_search)='' OR lower(a.application_ref) LIKE '%'||lower(pg_catalog.btrim(p_search))||'%' OR lower(c.first_name||' '||c.last_name) LIKE '%'||lower(pg_catalog.btrim(p_search))||'%' OR lower(c.email) LIKE '%'||lower(pg_catalog.btrim(p_search))||'%')
  ORDER BY a.created_at DESC,a.id DESC LIMIT p_limit OFFSET p_offset;
END;
$function$;

CREATE OR REPLACE FUNCTION public.read_dashboard_application(p_actor_profile_id uuid, p_application_id uuid)
RETURNS TABLE (application_id uuid, application_ref text, status text, source text, source_details text, created_at timestamptz, updated_at timestamptz, withdrawal_reason text, withdrawn_at timestamptz, candidate jsonb, job jsonb, assigned_recruiter jsonb, latest_assessment jsonb, status_history jsonb, assignment_history jsonb)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_actor_role text; v_actor_active boolean;
BEGIN
  SELECT p.role,p.is_active INTO v_actor_role,v_actor_active FROM public.profiles AS p WHERE p.id=p_actor_profile_id FOR SHARE;
  IF p_actor_profile_id IS NULL OR NOT FOUND OR v_actor_active IS DISTINCT FROM true OR v_actor_role IS NULL OR v_actor_role NOT IN ('admin','recruiter') THEN RAISE EXCEPTION 'Application detail actor is not authorized' USING ERRCODE = '42501'; END IF;
  IF p_application_id IS NULL THEN RAISE EXCEPTION 'Application ID is required' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  SELECT a.id::uuid,a.application_ref::text,a.status::text,a.source::text,a.source_details::text,a.created_at::timestamptz,a.updated_at::timestamptz,a.withdrawal_reason::text,a.withdrawn_at::timestamptz,
    pg_catalog.jsonb_build_object('id',c.id,'first_name',c.first_name,'last_name',c.last_name,'email',c.email,'phone',c.phone,'location',c.location,'linkedin_url',c.linkedin_url,'portfolio_url',c.portfolio_url,'professional_summary',c.professional_summary)::jsonb,
    pg_catalog.jsonb_build_object('id',j.id,'job_ref',j.job_ref,'title',j.title,'department',j.department,'location',j.location,'employment_type',j.employment_type,'applied_job_version_id',a.applied_job_version_id,'applied_job_version_number',av.version_number,'description',av.description,'responsibilities',av.responsibilities,'requirements',av.requirements)::jsonb,
    CASE WHEN r.id IS NULL THEN NULL::jsonb ELSE pg_catalog.jsonb_build_object('id',r.id,'full_name',r.full_name,'email',r.email)::jsonb END,
    (SELECT pg_catalog.jsonb_build_object('id',latest.id,'status',latest.status,'provider',latest.provider,'model_name',latest.model_name,'calculated_overall_score',latest.calculated_overall_score,'ai_recommendation',latest.ai_recommendation,'requires_human_review',latest.requires_human_review,'provider_calculated_disagreement',latest.provider_calculated_disagreement,'evidence_coverage_percent',latest.evidence_coverage_percent,'completed_at',latest.completed_at)::jsonb FROM public.assessments AS latest WHERE latest.application_id=a.id ORDER BY latest.created_at DESC,latest.id DESC LIMIT 1),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id',h.id,'previous_status',h.previous_status,'new_status',h.new_status,'changed_by',h.changed_by,'change_reason',h.change_reason,'created_at',h.created_at) ORDER BY h.created_at ASC,h.id ASC)::jsonb FROM public.application_status_history AS h WHERE h.application_id=a.id),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id',h.id,'previous_recruiter_id',h.previous_recruiter_id,'new_recruiter_id',h.new_recruiter_id,'changed_by',h.changed_by,'reason',h.reason,'created_at',h.created_at) ORDER BY h.created_at ASC,h.id ASC)::jsonb FROM public.assignment_history AS h WHERE h.application_id=a.id),'[]'::jsonb)
  FROM public.applications AS a JOIN public.candidates AS c ON c.id=a.candidate_id JOIN public.jobs AS j ON j.id=a.job_id JOIN public.job_versions AS av ON av.id=a.applied_job_version_id AND av.job_id=a.job_id LEFT JOIN public.profiles AS r ON r.id=a.assigned_recruiter_id
  WHERE a.id=p_application_id AND (v_actor_role='admin' OR a.assigned_recruiter_id=p_actor_profile_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_active_recruiters(p_actor_profile_id uuid)
RETURNS TABLE (recruiter_id uuid, full_name text, email text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_actor_role text; v_actor_active boolean;
BEGIN
  SELECT p.role,p.is_active INTO v_actor_role,v_actor_active FROM public.profiles AS p WHERE p.id=p_actor_profile_id FOR SHARE;
  IF p_actor_profile_id IS NULL OR NOT FOUND OR v_actor_active IS DISTINCT FROM true OR v_actor_role IS NULL OR v_actor_role <> 'admin' THEN RAISE EXCEPTION 'Only active administrators may list recruiters' USING ERRCODE = '42501'; END IF;
  RETURN QUERY SELECT p.id::uuid,p.full_name::text,p.email::text FROM public.profiles AS p WHERE p.role='recruiter' AND p.is_active IS TRUE ORDER BY lower(p.full_name),p.id;
END;
$function$;

REVOKE ALL ON FUNCTION public.read_dashboard_metrics(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.read_dashboard_metrics(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.list_dashboard_jobs(uuid,text,text,integer,integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_dashboard_jobs(uuid,text,text,integer,integer) TO service_role;
REVOKE ALL ON FUNCTION public.read_dashboard_job(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.read_dashboard_job(uuid,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.list_dashboard_applications(uuid,text,uuid,text,integer,integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_dashboard_applications(uuid,text,uuid,text,integer,integer) TO service_role;
REVOKE ALL ON FUNCTION public.read_dashboard_application(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.read_dashboard_application(uuid,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.list_active_recruiters(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_active_recruiters(uuid) TO service_role;
