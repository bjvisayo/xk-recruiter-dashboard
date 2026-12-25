/*
  XK Recruiter Dashboard
  Read-only production preflight for public.create_job_draft_version.

  Run this file in the Supabase SQL Editor only to inspect catalog state.
  Every executable statement below is a SELECT. This file does not invoke the
  function and contains no CREATE, ALTER, DROP, GRANT, REVOKE, or DML.

  The complete definition returned in section 1 is the authoritative input for
  preparing a replacement. Compare it with the corrected definition in the
  reviewed change before preparing any deployment SQL.
*/

/* -------------------------------------------------------------------------- */
/* 1. Overload inventory, signature, return type, and complete definition     */
/* -------------------------------------------------------------------------- */

WITH named_functions AS (
  SELECT
    p.oid,
    p.oid::regprocedure::text AS function_signature,
    pg_catalog.pg_get_function_identity_arguments(p.oid) AS identity_arguments,
    pg_catalog.pg_get_function_result(p.oid) AS return_type,
    count(*) OVER () AS overload_count
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n
    ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'create_job_draft_version'
)
SELECT
  oid,
  function_signature,
  identity_arguments,
  return_type,
  overload_count,
  overload_count = 1 AS exactly_one_named_function,
  pg_catalog.pg_get_functiondef(oid) AS current_definition
FROM named_functions
ORDER BY function_signature;

/* -------------------------------------------------------------------------- */
/* 2. Security configuration, language, owner, and search_path                */
/* -------------------------------------------------------------------------- */

SELECT
  p.oid,
  p.oid::regprocedure::text AS function_signature,
  pg_catalog.pg_get_function_identity_arguments(p.oid) AS identity_arguments,
  pg_catalog.pg_get_function_result(p.oid) AS return_type,
  pg_catalog.pg_get_userbyid(p.proowner) AS function_owner,
  p.prosecdef AS security_definer,
  l.lanname AS language,
  p.proconfig,
  CASE
    WHEN p.proconfig IS NULL THEN NULL
    ELSE (
      SELECT setting
      FROM pg_catalog.unnest(p.proconfig) AS config(setting)
      WHERE setting LIKE 'search_path=%'
      LIMIT 1
    )
  END AS search_path_setting
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = p.pronamespace
JOIN pg_catalog.pg_language AS l
  ON l.oid = p.prolang
WHERE n.nspname = 'public'
  AND p.proname = 'create_job_draft_version'
ORDER BY function_signature;

/* -------------------------------------------------------------------------- */
/* 3. Raw and expanded ACL evidence                                           */
/* -------------------------------------------------------------------------- */

SELECT
  p.oid,
  p.oid::regprocedure::text AS function_signature,
  p.proacl AS raw_function_acl,
  CASE WHEN p.proacl IS NULL THEN 'implicit default ACL' ELSE 'explicit proacl' END AS acl_source,
  pg_catalog.acldefault('f', p.proowner) AS owner_default_function_acl
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'create_job_draft_version'
ORDER BY function_signature;

SELECT
  p.oid,
  p.oid::regprocedure::text AS function_signature,
  acl.grantee AS grantee_oid,
  CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(acl.grantee) END AS grantee,
  acl.grantor AS grantor_oid,
  pg_catalog.pg_get_userbyid(acl.grantor) AS grantor,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = p.pronamespace
CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))) AS acl
WHERE n.nspname = 'public'
  AND p.proname = 'create_job_draft_version'
ORDER BY function_signature, grantee, acl.privilege_type;

/* -------------------------------------------------------------------------- */
/* 4. Effective EXECUTE privileges for relevant roles                         */
/* -------------------------------------------------------------------------- */

WITH target_functions AS (
  SELECT
    p.oid,
    p.oid::regprocedure::text AS function_signature,
    p.proacl,
    pg_catalog.acldefault('f', p.proowner) AS effective_acl_source
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n
    ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'create_job_draft_version'
), target_roles(role_name, role_oid) AS (
  SELECT requested.role_name, role_record.oid
  FROM (VALUES ('PUBLIC'), ('anon'), ('authenticated'), ('service_role'), ('postgres')) AS requested(role_name)
  LEFT JOIN pg_catalog.pg_roles AS role_record
    ON role_record.rolname = requested.role_name
)
SELECT
  f.function_signature,
  r.role_name,
  r.role_oid,
  CASE
    WHEN r.role_name = 'PUBLIC' THEN EXISTS (
      SELECT 1
      FROM pg_catalog.aclexplode(COALESCE(f.proacl, f.effective_acl_source)) AS acl
      WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
    )
    WHEN r.role_oid IS NULL THEN NULL
    ELSE pg_catalog.has_function_privilege(r.role_oid, f.oid, 'EXECUTE')
  END AS effective_execute,
  r.role_oid IS NOT NULL AS role_exists
FROM target_functions AS f
CROSS JOIN target_roles AS r
ORDER BY f.function_signature, r.role_name;

/* Expected review points against migration 0019:
   - exactly one public function with identity arguments: uuid, uuid;
   - return type: TABLE(job_id uuid, draft_version_id uuid, version_number integer);
   - language plpgsql, SECURITY DEFINER, and proconfig containing search_path=;
   - owner is the approved trusted owner;
   - EXECUTE is granted to service_role and not to anon/authenticated/PUBLIC.
*/
