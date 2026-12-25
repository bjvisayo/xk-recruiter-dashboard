/*
  XK Recruiter Dashboard
  Read-only production preflight for public.update_job_draft_version.

  Run this file in the Supabase SQL Editor only to inspect catalog state.
  Every executable statement below is a SELECT. This file does not invoke the
  function and contains no CREATE, ALTER, DROP, GRANT, REVOKE, or DML.

  The output is intentionally self-contained so it can be copied into the
  production-fix review record before any replacement SQL is prepared.
*/

/* -------------------------------------------------------------------------- */
/* 1. Overload inventory and full current definitions                         */
/* -------------------------------------------------------------------------- */

/*
  Lists every function with this name in public. The overload_count and
  exactly_one_named_function columns make overload drift immediately visible.
  pg_get_functiondef returns the complete currently installed definition.
*/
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
    AND p.proname = 'update_job_draft_version'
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
/* 2. Security configuration and language                                     */
/* -------------------------------------------------------------------------- */

/*
  Reports the owner, SECURITY DEFINER flag, language, raw proconfig, and the
  configured search_path for every overload. A NULL search_path means no
  function-local setting is recorded; an empty value is shown as an empty
  string rather than being confused with NULL.
*/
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
  AND p.proname = 'update_job_draft_version'
ORDER BY function_signature;

/* -------------------------------------------------------------------------- */
/* 3. Raw ACL, expanded ACL entries, and function default ACLs                */
/* -------------------------------------------------------------------------- */

/*
  Shows the raw function ACL exactly as stored in pg_proc. acl_source explains
  whether PostgreSQL is using an explicit proacl or the owner-based default
  function ACL because proacl is NULL.
*/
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
  AND p.proname = 'update_job_draft_version'
ORDER BY function_signature;

/*
  Expands explicit ACL entries into readable grantee, privilege, grantor, and
  grant-option rows. grantee_oid = 0 represents PUBLIC. This is the direct ACL
  evidence; role membership and PUBLIC inheritance are reported separately in
  the effective-privilege matrix below.
*/
SELECT
  p.oid,
  p.oid::regprocedure::text AS function_signature,
  acl.grantee AS grantee_oid,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  acl.grantor AS grantor_oid,
  pg_catalog.pg_get_userbyid(acl.grantor) AS grantor,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = p.pronamespace
CROSS JOIN LATERAL pg_catalog.aclexplode(p.proacl) AS acl
WHERE n.nspname = 'public'
  AND p.proname = 'update_job_draft_version'
ORDER BY function_signature, grantee, acl.privilege_type;

/*
  Shows database default function ACL rows relevant to the function owner and
  public schema. Default ACLs affect newly created functions; they do not by
  themselves prove the current function's effective privileges.
*/
SELECT
  d.defaclrole AS default_acl_owner_oid,
  pg_catalog.pg_get_userbyid(d.defaclrole) AS default_acl_owner,
  CASE WHEN d.defaclnamespace = 0 THEN 'database-wide' ELSE d.defaclnamespace::regnamespace::text END AS default_acl_namespace,
  d.defaclobjtype AS object_type,
  d.defaclacl AS default_acl
FROM pg_catalog.pg_default_acl AS d
WHERE d.defaclobjtype = 'f'
  AND (
    d.defaclnamespace = 0
    OR d.defaclnamespace = 'public'::regnamespace
    OR d.defaclrole IN (
      SELECT p.proowner
      FROM pg_catalog.pg_proc AS p
      JOIN pg_catalog.pg_namespace AS n
        ON n.oid = p.pronamespace
      WHERE n.nspname = 'public'
        AND p.proname = 'update_job_draft_version'
    )
  )
ORDER BY default_acl_owner, default_acl_namespace;

/* -------------------------------------------------------------------------- */
/* 4. Effective EXECUTE privilege matrix                                      */
/* -------------------------------------------------------------------------- */

/*
  Tests effective EXECUTE for the requested roles. has_function_privilege
  includes PUBLIC privileges and role membership where PostgreSQL can resolve
  the role. Missing named roles are reported as NULL rather than aborting the
  inspection. PUBLIC is evaluated directly from the ACL because PUBLIC is a
  privilege group, not a login role.
*/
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
    AND p.proname = 'update_job_draft_version'
),
target_roles(role_name, role_oid) AS (
  SELECT requested.role_name, role_record.oid
  FROM (
    VALUES ('PUBLIC'), ('anon'), ('authenticated'), ('service_role'), ('postgres')
  ) AS requested(role_name)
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
      WHERE acl.grantee = 0
        AND acl.privilege_type = 'EXECUTE'
    )
    WHEN r.role_oid IS NULL THEN NULL
    ELSE pg_catalog.has_function_privilege(r.role_oid, f.oid, 'EXECUTE')
  END AS effective_execute,
  CASE
    WHEN r.role_name = 'PUBLIC' THEN EXISTS (
      SELECT 1
      FROM pg_catalog.aclexplode(COALESCE(f.proacl, f.effective_acl_source)) AS acl
      WHERE acl.grantee = 0
        AND acl.privilege_type = 'EXECUTE'
    )
    WHEN r.role_oid IS NULL THEN NULL
    ELSE EXISTS (
      SELECT 1
      FROM pg_catalog.aclexplode(COALESCE(f.proacl, f.effective_acl_source)) AS acl
      WHERE acl.grantee = r.role_oid
        AND acl.privilege_type = 'EXECUTE'
    )
  END AS direct_acl_execute,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_roles AS role_record
    WHERE role_record.rolname = r.role_name
  ) AS role_exists
FROM target_functions AS f
CROSS JOIN target_roles AS r
ORDER BY f.function_signature, r.role_name;

/* -------------------------------------------------------------------------- */
/* 5. Compact review summary                                                   */
/* -------------------------------------------------------------------------- */

/*
  One-row summary suitable for copying into the deployment review. It does not
  assume an expected signature; it reports the number of named functions and
  all discovered signatures so the reviewer can compare them with migration
  0019 independently.
*/
SELECT
  count(*) AS overload_count,
  count(*) = 1 AS exactly_one_named_function,
  COALESCE(
    pg_catalog.array_agg(p.oid::regprocedure::text ORDER BY p.oid::regprocedure::text),
    ARRAY[]::text[]
  ) AS discovered_signatures
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'update_job_draft_version';
