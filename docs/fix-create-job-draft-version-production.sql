/*
  XK Recruiter Dashboard
  Targeted production replacement for public.create_job_draft_version.

  This script is intentionally fail-closed. It verifies the inspected
  production identity, security configuration, ownership, ACL, and effective
  privileges before replacement, then repeats those checks and verifies the
  corrected qualified references afterward.

  Run only in the verified production database after review. Execute with a
  client that stops on the first error. Any failed precondition or postcondition
  aborts the transaction; roll back the aborted transaction before retrying.
  This script changes one function definition only. It does not modify data,
  ownership, ACLs, or any other database object.
*/

BEGIN;

/* -------------------------------------------------------------------------- */
/* 1. Fail-closed production preconditions                                    */
/* -------------------------------------------------------------------------- */

DO $preflight$
DECLARE
  v_function_count integer;
  v_function_oid oid;
  v_schema_name name;
  v_function_name name;
  v_input_argument_count smallint;
  v_input_argument_types oidvector;
  v_all_argument_types oid[];
  v_argument_modes "char"[];
  v_argument_names text[];
  v_return_type oid;
  v_language_name name;
  v_owner name;
  v_security_definer boolean;
  v_config text[];
  v_acl aclitem[];
  v_expected_input_types oidvector := ARRAY[
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype
  ]::oidvector;
  v_expected_all_argument_types oid[] := ARRAY[
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.uuid'::regtype,
    'pg_catalog.int4'::regtype
  ];
  v_expected_argument_modes "char"[] := ARRAY[
    'i'::"char", 'i'::"char", 't'::"char", 't'::"char", 't'::"char"
  ];
BEGIN
  SELECT count(*)
    INTO v_function_count
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'create_job_draft_version';

  IF v_function_count <> 1 THEN
    RAISE EXCEPTION
      'Preflight failed: expected exactly one public.create_job_draft_version, found %',
      v_function_count;
  END IF;

  SELECT p.oid
    INTO v_function_oid
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'create_job_draft_version';

  SELECT n.nspname, p.proname, p.pronargs, p.proargtypes,
         p.proallargtypes, p.proargmodes, p.proargnames,
         p.prorettype, l.lanname, pg_catalog.pg_get_userbyid(p.proowner),
         p.prosecdef, p.proconfig, p.proacl
    INTO v_schema_name, v_function_name, v_input_argument_count,
         v_input_argument_types, v_all_argument_types, v_argument_modes,
         v_argument_names, v_return_type, v_language_name, v_owner,
         v_security_definer, v_config, v_acl
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
  WHERE p.oid = v_function_oid;

  IF v_schema_name <> 'public'
     OR v_function_name <> 'create_job_draft_version'
     OR v_input_argument_count <> 2
     OR v_input_argument_types IS DISTINCT FROM v_expected_input_types
     OR v_all_argument_types IS DISTINCT FROM v_expected_all_argument_types
     OR v_argument_modes IS DISTINCT FROM v_expected_argument_modes
     OR v_argument_names IS DISTINCT FROM ARRAY[
       'p_actor_profile_id', 'p_job_id', 'job_id', 'draft_version_id', 'version_number'
     ]::text[]
     OR v_return_type <> 'pg_catalog.record'::regtype
     OR pg_catalog.pg_get_function_result(v_function_oid) <>
        'TABLE(job_id uuid, draft_version_id uuid, version_number integer)'
     OR v_language_name <> 'plpgsql'
     OR v_owner <> 'postgres' THEN
    RAISE EXCEPTION 'Preflight failed: function identity, arguments, return type, language, or owner differs';
  END IF;

  IF NOT v_security_definer THEN
    RAISE EXCEPTION 'Preflight failed: SECURITY DEFINER is not enabled';
  END IF;

  IF v_config IS DISTINCT FROM ARRAY['search_path=""']::text[] THEN
    RAISE EXCEPTION 'Preflight failed: search_path is not exactly empty: %', v_config;
  END IF;

  SELECT p.proacl INTO v_acl
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = v_function_oid;

  IF v_acl IS NULL
     OR (SELECT count(*) FROM pg_catalog.aclexplode(v_acl)) <> 2
     OR EXISTS (
       WITH expected(grantee_name, grantor_name, privilege_type, is_grantable) AS (
         VALUES
           ('postgres'::text, 'postgres'::text, 'EXECUTE'::text, false),
           ('service_role'::text, 'postgres'::text, 'EXECUTE'::text, false)
       ), actual AS (
         SELECT
           CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE grantee.rolname END::text AS grantee_name,
           grantor.rolname::text AS grantor_name,
           acl.privilege_type::text,
           acl.is_grantable
         FROM pg_catalog.aclexplode(v_acl) AS acl
         LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
         LEFT JOIN pg_catalog.pg_roles AS grantor ON grantor.oid = acl.grantor
       )
       SELECT 1
       FROM (
         (SELECT * FROM actual EXCEPT SELECT * FROM expected)
         UNION ALL
         (SELECT * FROM expected EXCEPT SELECT * FROM actual)
       ) AS differences
     )
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(v_acl) AS acl
       LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
       WHERE acl.grantee = 0
          OR grantee.rolname IN ('authenticated', 'anon')
     ) THEN
    RAISE EXCEPTION 'Preflight failed: explicit ACL differs from postgres/service_role EXECUTE only';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon') THEN
    RAISE EXCEPTION 'Preflight failed: an expected role is missing';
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

/* -------------------------------------------------------------------------- */
/* 3. Fail-closed postconditions                                               */
/* -------------------------------------------------------------------------- */

DO $postflight$
DECLARE
  v_function_oid oid;
  v_definition text;
  v_owner name;
  v_acl aclitem[];
  v_config text[];
BEGIN
  SELECT p.oid, pg_catalog.pg_get_functiondef(p.oid),
         pg_catalog.pg_get_userbyid(p.proowner), p.proacl, p.proconfig
    INTO v_function_oid, v_definition, v_owner, v_acl, v_config
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'create_job_draft_version'
    AND p.proargtypes IS NOT DISTINCT FROM ARRAY[
      'pg_catalog.uuid'::regtype,
      'pg_catalog.uuid'::regtype
    ]::oidvector;

  IF v_function_oid IS NULL THEN
    RAISE EXCEPTION 'Postflight failed: replacement function is missing';
  END IF;

  IF v_definition !~ 'source_version\.job_id\s*=\s*p_job_id'
     OR v_definition !~ 'MAX\(version_rows\.version_number\)'
     OR v_definition !~ 'version_rows\.job_id\s*=\s*p_job_id'
     OR v_definition ~ '(^|[^.[:alnum:]_])AND[[:space:]]+job_id[[:space:]]*='
     OR v_definition ~ 'MAX\([[:space:]]*version_number[[:space:]]*\)' 
     OR v_definition ~ '(^|[^.[:alnum:]_])WHERE[[:space:]]+job_id[[:space:]]*=' THEN
    RAISE EXCEPTION 'Postflight failed: corrected qualified references are not installed';
  END IF;

  IF pg_catalog.pg_get_function_result(v_function_oid) <>
       'TABLE(job_id uuid, draft_version_id uuid, version_number integer)'
     OR (SELECT l.lanname
         FROM pg_catalog.pg_proc AS p
         JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
         WHERE p.oid = v_function_oid) <> 'plpgsql'
     OR v_owner <> 'postgres'
     OR NOT (SELECT p.prosecdef FROM pg_catalog.pg_proc AS p WHERE p.oid = v_function_oid)
     OR v_config IS DISTINCT FROM ARRAY['search_path=""']::text[] THEN
    RAISE EXCEPTION 'Postflight failed: identity or security configuration changed';
  END IF;

  IF v_acl IS NULL
     OR (SELECT count(*) FROM pg_catalog.aclexplode(v_acl)) <> 2
     OR EXISTS (
       WITH expected(grantee_name, grantor_name, privilege_type, is_grantable) AS (
         VALUES
           ('postgres'::text, 'postgres'::text, 'EXECUTE'::text, false),
           ('service_role'::text, 'postgres'::text, 'EXECUTE'::text, false)
       ), actual AS (
         SELECT
           CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE grantee.rolname END::text AS grantee_name,
           grantor.rolname::text AS grantor_name,
           acl.privilege_type::text,
           acl.is_grantable
         FROM pg_catalog.aclexplode(v_acl) AS acl
         LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
         LEFT JOIN pg_catalog.pg_roles AS grantor ON grantor.oid = acl.grantor
       )
       SELECT 1
       FROM (
         (SELECT * FROM actual EXCEPT SELECT * FROM expected)
         UNION ALL
         (SELECT * FROM expected EXCEPT SELECT * FROM actual)
       ) AS differences
     )
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(v_acl) AS acl
       LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
       WHERE acl.grantee = 0
          OR grantee.rolname IN ('authenticated', 'anon')
     )
     OR NOT pg_catalog.has_function_privilege('postgres', v_function_oid, 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role', v_function_oid, 'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated', v_function_oid, 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', v_function_oid, 'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(v_acl) AS acl
       WHERE acl.grantee = 0
         AND acl.privilege_type = 'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'Postflight failed: ACL or effective EXECUTE privileges changed';
  END IF;
END;
$postflight$;

COMMIT;
