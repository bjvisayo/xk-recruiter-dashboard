/*
  Targeted production correction for public.update_job_draft_version.

  Review-only deployment script. Do not execute until the preflight guards and
  replacement have been approved. This script changes one function definition
  and does not alter ownership, ACLs, tables, triggers, or other functions.
*/

BEGIN;

/* -------------------------------------------------------------------------- */
/* 1. Verified-production preflight guards                                    */
/* -------------------------------------------------------------------------- */

DO $preflight$
DECLARE
  v_function_count integer;
  v_function_oid oid;
  v_schema_name name;
  v_function_name name;
  v_argument_count smallint;
  v_argument_types oidvector;
  v_all_argument_types oid[];
  v_argument_modes "char"[];
  v_argument_names text[];
  v_return_type oid;
  v_language_name name;
  v_expected_argument_types oidvector := ARRAY[
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.jsonb'::regtype,
    'pg_catalog.jsonb'::regtype
  ]::oidvector;
  v_expected_all_argument_types oid[] := ARRAY[
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.jsonb'::regtype,
    'pg_catalog.jsonb'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.int4'::regtype
  ];
  v_expected_argument_modes "char"[] := ARRAY[
    'i'::"char", 'i'::"char", 'i'::"char", 'i'::"char",
    'i'::"char", 'i'::"char", 'i'::"char", 'i'::"char",
    'i'::"char", 'i'::"char", 'i'::"char", 'i'::"char",
    'i'::"char", 'i'::"char", 'i'::"char", 'i'::"char",
    't'::"char", 't'::"char", 't'::"char"
  ];
  v_acl aclitem[];
BEGIN
  SELECT count(*)
    INTO v_function_count
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n
    ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'update_job_draft_version';

  IF v_function_count <> 1 THEN
    RAISE EXCEPTION
      'Preflight failed: expected exactly one public.update_job_draft_version, found %',
      v_function_count;
  END IF;

  SELECT p.oid
    INTO v_function_oid
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n
    ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'update_job_draft_version';

  IF v_function_oid IS NULL THEN
    RAISE EXCEPTION 'Preflight failed: function OID could not be retrieved';
  END IF;

  SELECT n.nspname, p.proname, p.pronargs, p.proargtypes, p.proallargtypes,
         p.proargmodes, p.proargnames, p.prorettype, l.lanname
    INTO v_schema_name, v_function_name, v_argument_count, v_argument_types,
         v_all_argument_types, v_argument_modes, v_argument_names, v_return_type, v_language_name
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
  WHERE p.oid = v_function_oid;

  IF v_language_name <> 'plpgsql' THEN
    RAISE EXCEPTION 'Preflight failed: function language is not plpgsql';
  END IF;

  IF v_schema_name <> 'public'
     OR v_function_name <> 'update_job_draft_version'
     OR v_argument_count <> 16
     OR v_argument_types IS DISTINCT FROM v_expected_argument_types THEN
    RAISE EXCEPTION 'Preflight failed: unexpected function identity or argument types';
  END IF;

  IF v_return_type <> 'pg_catalog.record'::regtype
     OR v_all_argument_types IS DISTINCT FROM v_expected_all_argument_types
     OR v_argument_modes IS DISTINCT FROM v_expected_argument_modes
     OR v_argument_names[17:19] IS DISTINCT FROM ARRAY['job_id', 'draft_version_id', 'version_number']::text[]
     OR pg_catalog.pg_get_function_result(v_function_oid) <>
        'TABLE(job_id uuid, draft_version_id uuid, version_number integer)' THEN
    RAISE EXCEPTION
      'Preflight failed: unexpected return type: %',
      pg_catalog.pg_get_function_result(v_function_oid);
  END IF;

  IF pg_catalog.pg_get_userbyid(
      (SELECT p.proowner FROM pg_catalog.pg_proc AS p WHERE p.oid = v_function_oid)
    ) <> 'postgres' THEN
    RAISE EXCEPTION 'Preflight failed: function owner is not postgres';
  END IF;

  IF NOT (SELECT p.prosecdef FROM pg_catalog.pg_proc AS p WHERE p.oid = v_function_oid) THEN
    RAISE EXCEPTION 'Preflight failed: SECURITY DEFINER is not enabled';
  END IF;

  IF (SELECT l.lanname
      FROM pg_catalog.pg_proc AS p
      JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
      WHERE p.oid = v_function_oid) <> 'plpgsql' THEN
    RAISE EXCEPTION 'Preflight failed: function language is not plpgsql';
  END IF;

  IF (SELECT p.proconfig FROM pg_catalog.pg_proc AS p WHERE p.oid = v_function_oid)
      IS DISTINCT FROM ARRAY['search_path=""']::text[] THEN
    RAISE EXCEPTION 'Preflight failed: function search_path is not exactly empty';
  END IF;

  SELECT p.proacl INTO v_acl
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = v_function_oid;

  IF (SELECT count(*)
      FROM pg_catalog.aclexplode(COALESCE(v_acl, ARRAY[]::pg_catalog.aclitem[]))) <> 2
     OR NOT EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(COALESCE(v_acl, ARRAY[]::pg_catalog.aclitem[])) AS acl
       JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
       JOIN pg_catalog.pg_roles AS grantor ON grantor.oid = acl.grantor
       WHERE grantee.rolname = 'postgres'
         AND grantor.rolname = 'postgres'
         AND acl.privilege_type = 'EXECUTE'
         AND acl.is_grantable = false
     )
     OR NOT EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(COALESCE(v_acl, ARRAY[]::pg_catalog.aclitem[])) AS acl
       JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
       JOIN pg_catalog.pg_roles AS grantor ON grantor.oid = acl.grantor
       WHERE grantee.rolname = 'service_role'
         AND grantor.rolname = 'postgres'
         AND acl.privilege_type = 'EXECUTE'
         AND acl.is_grantable = false
     )
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(COALESCE(v_acl, ARRAY[]::pg_catalog.aclitem[])) AS acl
       WHERE acl.grantee = 0
     ) THEN
    RAISE EXCEPTION
      'Preflight failed: ACL must contain only non-grantable EXECUTE for postgres and service_role, granted by postgres; actual: %',
      v_acl;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon') THEN
    RAISE EXCEPTION 'Preflight failed: one or more expected roles are missing';
  END IF;

  IF NOT pg_catalog.has_function_privilege('postgres', v_function_oid, 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role', v_function_oid, 'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated', v_function_oid, 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', v_function_oid, 'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(v_acl) AS acl
       WHERE acl.grantee = 0
         AND acl.privilege_type = 'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'Preflight failed: effective EXECUTE privileges differ from verified production';
  END IF;
END;
$preflight$;

/* -------------------------------------------------------------------------- */
/* 2. One-function replacement                                                */
/* -------------------------------------------------------------------------- */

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

/* -------------------------------------------------------------------------- */
/* 3. Post-update verification                                                */
/* -------------------------------------------------------------------------- */

DO $post_update$
DECLARE
  v_function_count integer;
  v_function_oid oid;
  v_schema_name name;
  v_function_name name;
  v_argument_count smallint;
  v_argument_types oidvector;
  v_all_argument_types oid[];
  v_argument_modes "char"[];
  v_argument_names text[];
  v_return_type oid;
  v_language_name name;
  v_expected_argument_types oidvector := ARRAY[
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.jsonb'::regtype,
    'pg_catalog.jsonb'::regtype
  ]::oidvector;
  v_expected_all_argument_types oid[] := ARRAY[
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.numeric'::regtype,
    'pg_catalog.text'::regtype,
    'pg_catalog.jsonb'::regtype,
    'pg_catalog.jsonb'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.int4'::regtype
  ];
  v_expected_argument_modes "char"[] := ARRAY[
    'i'::"char", 'i'::"char", 'i'::"char", 'i'::"char",
    'i'::"char", 'i'::"char", 'i'::"char", 'i'::"char",
    'i'::"char", 'i'::"char", 'i'::"char", 'i'::"char",
    'i'::"char", 'i'::"char", 'i'::"char", 'i'::"char",
    't'::"char", 't'::"char", 't'::"char"
  ];
  v_definition text;
  v_acl aclitem[];
BEGIN
  SELECT count(*)
    INTO v_function_count
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'update_job_draft_version';

  IF v_function_count <> 1 THEN
    RAISE EXCEPTION 'Post-update verification failed: expected function identity is not unique';
  END IF;

  SELECT p.oid
    INTO v_function_oid
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'update_job_draft_version';

  IF v_function_oid IS NULL THEN
    RAISE EXCEPTION 'Post-update verification failed: function OID could not be retrieved';
  END IF;

  SELECT n.nspname, p.proname, p.pronargs, p.proargtypes, p.proallargtypes,
         p.proargmodes, p.proargnames, p.prorettype, l.lanname
    INTO v_schema_name, v_function_name, v_argument_count, v_argument_types,
         v_all_argument_types, v_argument_modes, v_argument_names, v_return_type, v_language_name
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
  WHERE p.oid = v_function_oid;

  IF v_schema_name <> 'public'
     OR v_function_name <> 'update_job_draft_version'
     OR v_argument_count <> 16
     OR v_argument_types IS DISTINCT FROM v_expected_argument_types THEN
    RAISE EXCEPTION 'Post-update verification failed: unexpected function identity or argument types';
  END IF;

  IF v_return_type <> 'pg_catalog.record'::regtype
     OR v_all_argument_types IS DISTINCT FROM v_expected_all_argument_types
     OR v_argument_modes IS DISTINCT FROM v_expected_argument_modes
     OR v_argument_names[17:19] IS DISTINCT FROM ARRAY['job_id', 'draft_version_id', 'version_number']::text[]
     OR pg_catalog.pg_get_function_result(v_function_oid) <>
        'TABLE(job_id uuid, draft_version_id uuid, version_number integer)' THEN
    RAISE EXCEPTION 'Post-update verification failed: unexpected return type';
  END IF;

  IF v_language_name <> 'plpgsql' THEN
    RAISE EXCEPTION 'Post-update verification failed: function language is not plpgsql';
  END IF;

  SELECT pg_catalog.pg_get_functiondef(v_function_oid), p.proacl
    INTO v_definition, v_acl
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = v_function_oid;

  IF position('SELECT draft_version.version_number' IN v_definition) = 0
     OR position('FROM public.job_versions AS draft_version' IN v_definition) = 0 THEN
    RAISE EXCEPTION 'Post-update verification failed: corrected qualified reference is absent';
  END IF;

  IF v_definition ~ 'SELECT[[:space:]]+version_number[[:space:]]+INTO' THEN
    RAISE EXCEPTION 'Post-update verification failed: unqualified ambiguous SELECT remains';
  END IF;

  IF pg_catalog.pg_get_userbyid((SELECT p.proowner FROM pg_catalog.pg_proc AS p WHERE p.oid = v_function_oid)) <> 'postgres'
     OR NOT (SELECT p.prosecdef FROM pg_catalog.pg_proc AS p WHERE p.oid = v_function_oid)
     OR (SELECT p.proconfig FROM pg_catalog.pg_proc AS p WHERE p.oid = v_function_oid)
          IS DISTINCT FROM ARRAY['search_path=""']::text[] THEN
    RAISE EXCEPTION 'Post-update verification failed: owner, SECURITY DEFINER, or search_path changed';
  END IF;

  IF (SELECT count(*)
      FROM pg_catalog.aclexplode(COALESCE(v_acl, ARRAY[]::pg_catalog.aclitem[]))) <> 2
     OR NOT EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(COALESCE(v_acl, ARRAY[]::pg_catalog.aclitem[])) AS acl
       JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
       JOIN pg_catalog.pg_roles AS grantor ON grantor.oid = acl.grantor
       WHERE grantee.rolname = 'postgres'
         AND grantor.rolname = 'postgres'
         AND acl.privilege_type = 'EXECUTE'
         AND acl.is_grantable = false
     )
     OR NOT EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(COALESCE(v_acl, ARRAY[]::pg_catalog.aclitem[])) AS acl
       JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
       JOIN pg_catalog.pg_roles AS grantor ON grantor.oid = acl.grantor
       WHERE grantee.rolname = 'service_role'
         AND grantor.rolname = 'postgres'
         AND acl.privilege_type = 'EXECUTE'
         AND acl.is_grantable = false
     )
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(COALESCE(v_acl, ARRAY[]::pg_catalog.aclitem[])) AS acl
       WHERE acl.grantee = 0
     ) THEN
    RAISE EXCEPTION 'Post-update verification failed: ACL changed: %', v_acl;
  END IF;

  IF NOT pg_catalog.has_function_privilege('postgres', v_function_oid, 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role', v_function_oid, 'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated', v_function_oid, 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', v_function_oid, 'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(v_acl) AS acl
       WHERE acl.grantee = 0
         AND acl.privilege_type = 'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'Post-update verification failed: EXECUTE privileges are not restricted';
  END IF;
END;
$post_update$;

COMMIT;
