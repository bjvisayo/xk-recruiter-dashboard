/*
  XK Recruiter Dashboard
  Read-only live-database preflight for migration 0019.

  This is a SQL Editor inspection script, not migration SQL. Every executable
  statement is a SELECT (including catalog and data inspection). It contains no
  CREATE, ALTER, DROP, INSERT, UPDATE, DELETE, GRANT, REVOKE, RPC invocation,
  or migration-history change.

  Important interpretation:
    - This script does not claim that migration 0019 is applied.
    - PASS means that the inspected live-database fact matches the expected
      prerequisite or post-migration contract at inspection time.
    - MISSING/FAIL identifies a prerequisite or contract mismatch.
    - WARNING identifies drift or data that needs human review but is not by
      itself proof that migration 0019 cannot be applied.
    - A catalog object with the expected name is not proof that its definition
      matches the checked-in migration; the definition/configuration columns
      are included for comparison.

  Safe execution:
    - The object and catalog checks use joins and to_regclass-style catalog
      inspection patterns, so missing objects produce rows rather than failing.
    - Run the data-integrity SELECTs in section 7 only when section 1 reports
      all four prerequisite tables PRESENT. PostgreSQL cannot parse a direct
      table reference if that table does not exist; keeping these checks as
      separate SELECT statements lets the SQL Editor user skip that section
      after a failed prerequisite check without losing the catalog report.
*/

/* -------------------------------------------------------------------------- */
/* 0. Connection context                                                      */
/* -------------------------------------------------------------------------- */

SELECT current_database() AS database_name,
       current_user AS executing_role,
       current_schema() AS current_schema,
       pg_catalog.now() AS inspected_at;
/* Expected: the operator confirms this is the intended live database and a
   read-only inspection context. This proves connection context only. */

/* -------------------------------------------------------------------------- */
/* 1. Required tables and columns from 0003                                    */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (
  VALUES ('jobs'), ('job_versions'), ('job_criteria'), ('job_questions')
)
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind,
       c.relrowsecurity,
       c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_namespace AS n
  ON n.nspname = 'public'
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = n.oid
 AND c.relname = e.table_name
ORDER BY e.table_name;
/* Expected: four PRESENT ordinary tables. This proves the 0003 table
   prerequisites exist, not that their columns or constraints are correct. */

WITH expected(table_name, column_name, expected_type, expected_udt, expected_nullable) AS (
  VALUES
    ('jobs', 'id', 'uuid', 'uuid', 'NO'),
    ('jobs', 'job_ref', 'text', 'text', 'NO'),
    ('jobs', 'title', 'text', 'text', 'NO'),
    ('jobs', 'department', 'text', 'text', 'YES'),
    ('jobs', 'location', 'text', 'text', 'YES'),
    ('jobs', 'employment_type', 'text', 'text', 'YES'),
    ('jobs', 'status', 'text', 'text', 'NO'),
    ('jobs', 'default_recruiter_id', 'uuid', 'uuid', 'YES'),
    ('jobs', 'created_by', 'uuid', 'uuid', 'NO'),
    ('jobs', 'published_at', 'timestamp with time zone', 'timestamptz', 'YES'),
    ('jobs', 'closed_at', 'timestamp with time zone', 'timestamptz', 'YES'),
    ('jobs', 'current_job_version_id', 'uuid', 'uuid', 'YES'),
    ('jobs', 'created_at', 'timestamp with time zone', 'timestamptz', 'NO'),
    ('jobs', 'updated_at', 'timestamp with time zone', 'timestamptz', 'NO'),
    ('job_versions', 'id', 'uuid', 'uuid', 'NO'),
    ('job_versions', 'job_id', 'uuid', 'uuid', 'NO'),
    ('job_versions', 'version_number', 'integer', 'int4', 'NO'),
    ('job_versions', 'title', 'text', 'text', 'NO'),
    ('job_versions', 'department', 'text', 'text', 'YES'),
    ('job_versions', 'location', 'text', 'text', 'YES'),
    ('job_versions', 'employment_type', 'text', 'text', 'YES'),
    ('job_versions', 'description', 'text', 'text', 'NO'),
    ('job_versions', 'responsibilities', 'text', 'text', 'YES'),
    ('job_versions', 'requirements', 'text', 'text', 'NO'),
    ('job_versions', 'assessment_instructions', 'text', 'text', 'YES'),
    ('job_versions', 'threshold_shortlist_min', 'numeric', 'numeric', 'NO'),
    ('job_versions', 'threshold_maybe_min', 'numeric', 'numeric', 'NO'),
    ('job_versions', 'min_evidence_coverage_percent', 'numeric', 'numeric', 'YES'),
    ('job_versions', 'published_by', 'uuid', 'uuid', 'YES'),
    ('job_versions', 'published_at', 'timestamp with time zone', 'timestamptz', 'YES'),
    ('job_versions', 'change_summary', 'text', 'text', 'YES'),
    ('job_versions', 'created_at', 'timestamp with time zone', 'timestamptz', 'NO'),
    ('job_versions', 'updated_at', 'timestamp with time zone', 'timestamptz', 'NO'),
    ('job_criteria', 'id', 'uuid', 'uuid', 'NO'),
    ('job_criteria', 'job_version_id', 'uuid', 'uuid', 'NO'),
    ('job_criteria', 'criterion_key', 'text', 'text', 'NO'),
    ('job_criteria', 'label', 'text', 'text', 'NO'),
    ('job_criteria', 'description', 'text', 'text', 'NO'),
    ('job_criteria', 'weight', 'numeric', 'numeric', 'NO'),
    ('job_criteria', 'sort_order', 'integer', 'int4', 'NO'),
    ('job_criteria', 'is_required', 'boolean', 'bool', 'NO'),
    ('job_criteria', 'created_at', 'timestamp with time zone', 'timestamptz', 'NO'),
    ('job_criteria', 'updated_at', 'timestamp with time zone', 'timestamptz', 'NO'),
    ('job_questions', 'id', 'uuid', 'uuid', 'NO'),
    ('job_questions', 'job_version_id', 'uuid', 'uuid', 'NO'),
    ('job_questions', 'question_key', 'text', 'text', 'NO'),
    ('job_questions', 'question_text', 'text', 'text', 'NO'),
    ('job_questions', 'question_type', 'text', 'text', 'NO'),
    ('job_questions', 'options', 'jsonb', 'jsonb', 'YES'),
    ('job_questions', 'is_required', 'boolean', 'bool', 'NO'),
    ('job_questions', 'sort_order', 'integer', 'int4', 'NO'),
    ('job_questions', 'created_at', 'timestamp with time zone', 'timestamptz', 'NO'),
    ('job_questions', 'updated_at', 'timestamp with time zone', 'timestamptz', 'NO')
)
SELECT e.table_name,
       e.column_name,
       CASE
         WHEN c.column_name IS NULL THEN 'MISSING'
         WHEN c.data_type = e.expected_type
          AND c.udt_name = e.expected_udt
          AND c.is_nullable = e.expected_nullable THEN 'PASS'
         ELSE 'MISMATCH'
       END AS result,
       c.ordinal_position,
       c.data_type,
       c.udt_name,
       c.is_nullable,
       c.column_default,
       e.expected_type,
       e.expected_udt,
       e.expected_nullable
FROM expected AS e
LEFT JOIN information_schema.columns AS c
  ON c.table_schema = 'public'
 AND c.table_name = e.table_name
 AND c.column_name = e.column_name
ORDER BY e.table_name, e.column_name;
/* Expected: PASS for every row. This proves the columns used by 0019 RPCs and
   the cloned child rows have the expected visible types/nullability. */

/* -------------------------------------------------------------------------- */
/* 2. Required constraints and indexes from 0003                                */
/* -------------------------------------------------------------------------- */

WITH expected(table_name, constraint_name) AS (
  VALUES
    ('jobs', 'jobs_pkey'), ('jobs', 'jobs_job_ref_key'),
    ('jobs', 'jobs_default_recruiter_fkey'), ('jobs', 'jobs_created_by_fkey'),
    ('jobs', 'jobs_status_check'), ('jobs', 'jobs_title_check'),
    ('jobs', 'jobs_current_job_version_fkey'),
    ('job_versions', 'job_versions_pkey'),
    ('job_versions', 'job_versions_id_job_id_key'),
    ('job_versions', 'job_versions_job_version_key'),
    ('job_versions', 'job_versions_job_fkey'),
    ('job_versions', 'job_versions_published_by_fkey'),
    ('job_versions', 'job_versions_version_number_check'),
    ('job_versions', 'job_versions_title_check'),
    ('job_versions', 'job_versions_description_check'),
    ('job_versions', 'job_versions_requirements_check'),
    ('job_versions', 'job_versions_threshold_shortlist_check'),
    ('job_versions', 'job_versions_threshold_maybe_check'),
    ('job_versions', 'job_versions_threshold_order_check'),
    ('job_versions', 'job_versions_evidence_threshold_check'),
    ('job_versions', 'job_versions_publication_fields_check'),
    ('job_criteria', 'job_criteria_pkey'),
    ('job_criteria', 'job_criteria_version_key'),
    ('job_criteria', 'job_criteria_version_fkey'),
    ('job_criteria', 'job_criteria_key_check'),
    ('job_criteria', 'job_criteria_label_check'),
    ('job_criteria', 'job_criteria_description_check'),
    ('job_criteria', 'job_criteria_weight_check'),
    ('job_criteria', 'job_criteria_sort_order_check'),
    ('job_questions', 'job_questions_pkey'),
    ('job_questions', 'job_questions_version_key'),
    ('job_questions', 'job_questions_version_fkey'),
    ('job_questions', 'job_questions_key_check'),
    ('job_questions', 'job_questions_text_check'),
    ('job_questions', 'job_questions_type_check'),
    ('job_questions', 'job_questions_sort_order_check')
)
SELECT e.table_name,
       e.constraint_name,
       CASE WHEN con.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       con.contype,
       con.convalidated,
       pg_catalog.pg_get_constraintdef(con.oid, true) AS definition
FROM expected AS e
LEFT JOIN pg_catalog.pg_namespace AS n ON n.nspname = 'public'
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = n.oid AND c.relname = e.table_name
LEFT JOIN pg_catalog.pg_constraint AS con
  ON con.conrelid = c.oid AND con.conname = e.constraint_name
ORDER BY e.table_name, e.constraint_name;
/* Expected: PRESENT and convalidated = true for every row. Compare returned
   definitions with 0003; this proves the guards relied on by 0019 are present. */

WITH expected(table_name, index_name) AS (
  VALUES ('jobs', 'jobs_status_created_at_idx'),
         ('jobs', 'jobs_default_recruiter_idx'),
         ('jobs', 'jobs_current_job_version_idx'),
         ('job_versions', 'job_versions_job_published_at_idx'),
         ('job_criteria', 'job_criteria_version_sort_order_idx'),
         ('job_questions', 'job_questions_version_sort_order_idx')
)
SELECT e.table_name,
       e.index_name,
       CASE WHEN i.indexrelid IS NULL THEN 'MISSING'
            WHEN i.indisvalid AND i.indisready THEN 'PASS'
            ELSE 'INVALID_OR_NOT_READY' END AS result,
       pg_catalog.pg_get_indexdef(i.indexrelid) AS index_definition,
       i.indisunique,
       i.indisvalid,
       i.indisready
FROM expected AS e
LEFT JOIN pg_catalog.pg_namespace AS n ON n.nspname = 'public'
LEFT JOIN pg_catalog.pg_class AS t
  ON t.relnamespace = n.oid AND t.relname = e.table_name
LEFT JOIN pg_catalog.pg_class AS idx
  ON idx.relnamespace = n.oid AND idx.relname = e.index_name
LEFT JOIN pg_catalog.pg_index AS i
  ON i.indexrelid = idx.oid AND i.indrelid = t.oid
ORDER BY e.table_name, e.index_name;
/* Expected: PASS for every row and definitions matching 0003. */

/* -------------------------------------------------------------------------- */
/* 3. Existing publication/current-version and child immutability triggers      */
/* -------------------------------------------------------------------------- */

WITH expected(table_name, trigger_name, expected_function) AS (
  VALUES
    ('jobs', 'jobs_guard_current_job_version', 'guard_current_job_version'),
    ('job_versions', 'job_versions_guard_immutability', 'guard_published_job_version'),
    ('job_criteria', 'job_criteria_guard_parent_immutability', 'guard_published_job_child'),
    ('job_questions', 'job_questions_guard_parent_immutability', 'guard_published_job_child')
)
SELECT e.table_name,
       e.trigger_name,
       CASE WHEN tg.oid IS NULL THEN 'MISSING'
            WHEN tg.tgenabled = 'D' THEN 'DISABLED'
            ELSE 'PRESENT' END AS result,
       pg_catalog.pg_get_triggerdef(tg.oid, true) AS trigger_definition,
       e.expected_function
FROM expected AS e
LEFT JOIN pg_catalog.pg_namespace AS n ON n.nspname = 'public'
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = n.oid AND c.relname = e.table_name
LEFT JOIN pg_catalog.pg_trigger AS tg
  ON tg.tgrelid = c.oid
 AND tg.tgname = e.trigger_name
 AND NOT tg.tgisinternal
ORDER BY e.table_name, e.trigger_name;
/* Expected: PRESENT and enabled. This proves the existing published-version,
   published-child, and current-version protections are still installed; it
   does not prove their bodies match unless compared with 0003. */

/* -------------------------------------------------------------------------- */
/* 4. 0019 helper/RPC signatures and definitions                               */
/* -------------------------------------------------------------------------- */

WITH expected(function_name, identity_arguments) AS (
  VALUES
    ('validate_job_draft_payload',
     'text, text, text, numeric, numeric, numeric, jsonb, jsonb'),
    ('require_active_job_admin', 'uuid'),
    ('validate_job_default_recruiter', 'uuid'),
    ('create_job_with_draft',
     'uuid, text, text, text, text, uuid, text, text, text, text, numeric, numeric, numeric, jsonb, jsonb'),
    ('create_job_draft_version', 'uuid, uuid'),
    ('update_job_draft_version',
     'uuid, uuid, text, text, text, text, text, text, text, text, numeric, numeric, numeric, text, jsonb, jsonb')
)
SELECT e.function_name,
       e.identity_arguments AS expected_identity_arguments,
       CASE WHEN p.oid IS NULL THEN 'MISSING'
            WHEN p.prosecdef AND p.prolang = (SELECT oid FROM pg_catalog.pg_language WHERE lanname = 'plpgsql')
             AND p.proconfig @> ARRAY['search_path=']::text[] THEN 'PASS'
            ELSE 'DEFINITION_OR_SECURITY_MISMATCH' END AS result,
       p.oid::regprocedure AS function_signature,
       pg_catalog.pg_get_function_identity_arguments(p.oid) AS actual_identity_arguments,
       pg_catalog.pg_get_function_result(p.oid) AS return_type,
       pg_catalog.pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       p.proconfig AS configuration,
       p.proacl AS acl,
       pg_catalog.pg_get_functiondef(p.oid) AS definition
FROM expected AS e
LEFT JOIN pg_catalog.pg_proc AS p
  ON p.pronamespace = (SELECT oid FROM pg_catalog.pg_namespace WHERE nspname = 'public')
 AND p.proname = e.function_name
 AND pg_catalog.pg_get_function_identity_arguments(p.oid) = e.identity_arguments
ORDER BY e.function_name;
/* Expected: one PASS row per function. The full definition is returned so the
   operator can compare it to 0019; SECURITY DEFINER and an empty search_path
   are particularly important for these trusted functions. */

/* -------------------------------------------------------------------------- */
/* 5. Ownership and execution privileges                                       */
/* -------------------------------------------------------------------------- */

WITH expected(function_name, identity_arguments, intended_rpc) AS (
  VALUES
    ('validate_job_draft_payload', 'text, text, text, numeric, numeric, numeric, jsonb, jsonb', false),
    ('require_active_job_admin', 'uuid', false),
    ('validate_job_default_recruiter', 'uuid', false),
    ('create_job_with_draft', 'uuid, text, text, text, text, uuid, text, text, text, text, numeric, numeric, numeric, jsonb, jsonb', true),
    ('create_job_draft_version', 'uuid, uuid', true),
    ('update_job_draft_version', 'uuid, uuid, text, text, text, text, text, text, text, text, numeric, numeric, numeric, text, jsonb, jsonb', true)
), found AS (
  SELECT e.*, p.oid, p.proowner AS owner_oid,
         pg_catalog.pg_get_userbyid(p.proowner) AS owner
  FROM expected AS e
  LEFT JOIN pg_catalog.pg_proc AS p
    ON p.pronamespace = (SELECT oid FROM pg_catalog.pg_namespace WHERE nspname = 'public')
   AND p.proname = e.function_name
   AND pg_catalog.pg_get_function_identity_arguments(p.oid) = e.identity_arguments
)
SELECT function_name,
       intended_rpc,
       CASE
         WHEN f.oid IS NULL THEN 'MISSING'
         WHEN owner IN ('anon', 'authenticated') THEN 'FAIL_UNTRUSTED_OWNER'
         WHEN intended_rpc
          AND (NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
               OR NOT has_function_privilege('service_role', f.oid, 'EXECUTE')) THEN 'FAIL_SERVICE_ROLE_EXECUTE'
         WHEN NOT intended_rpc
          AND EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
          AND has_function_privilege('service_role', f.oid, 'EXECUTE') THEN 'WARNING_INTERNAL_HELPER_EXECUTABLE'
         WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon')
          AND has_function_privilege('anon', f.oid, 'EXECUTE') THEN 'FAIL_ANON_EXECUTE'
         WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
          AND has_function_privilege('authenticated', f.oid, 'EXECUTE') THEN 'FAIL_AUTHENTICATED_EXECUTE'
         WHEN EXISTS (
                SELECT 1
                FROM aclexplode(COALESCE(
                  (SELECT p2.proacl FROM pg_catalog.pg_proc AS p2 WHERE p2.oid = f.oid),
                  acldefault('f', f.owner_oid)
                )) AS acl
                WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
              ) THEN 'FAIL_PUBLIC_EXECUTE'
         ELSE 'PASS'
       END AS result,
       owner,
       CASE WHEN f.oid IS NOT NULL AND EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
            THEN has_function_privilege('service_role', f.oid, 'EXECUTE') END AS service_role_execute,
       CASE WHEN f.oid IS NOT NULL AND EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon')
            THEN has_function_privilege('anon', f.oid, 'EXECUTE') END AS anon_execute,
       CASE WHEN f.oid IS NOT NULL AND EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
            THEN has_function_privilege('authenticated', f.oid, 'EXECUTE') END AS authenticated_execute,
       CASE WHEN f.oid IS NOT NULL THEN EXISTS (
         SELECT 1
         FROM aclexplode(COALESCE(
           (SELECT p2.proacl FROM pg_catalog.pg_proc AS p2 WHERE p2.oid = f.oid),
           acldefault('f', f.owner_oid)
         )) AS acl
         WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
       ) END AS public_execute
FROM found AS f
ORDER BY function_name;
/* Expected: the three intended RPCs PASS with service_role_execute=true and
   anon/authenticated/public execution false. The three helpers should have no
   client or service-role execution. Owners must be trusted, non-client roles;
   exact owner identity is deployment-specific and is therefore shown. */

/* -------------------------------------------------------------------------- */
/* 6. All 0019 function overloads: detect ambiguous/conflicting signatures      */
/* -------------------------------------------------------------------------- */

SELECT p.oid::regprocedure AS function_signature,
       p.proname,
       pg_catalog.pg_get_function_result(p.oid) AS return_type,
       pg_catalog.pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       p.proconfig AS configuration,
       p.proacl AS acl
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'validate_job_draft_payload', 'require_active_job_admin',
    'validate_job_default_recruiter', 'create_job_with_draft',
    'create_job_draft_version', 'update_job_draft_version'
  )
ORDER BY p.proname, p.oid::regprocedure::text;
/* Expected: exactly the six signatures in sections 4/5, with no extra
   overloads that could make a server RPC call ambiguous. */

/* -------------------------------------------------------------------------- */
/* 7. Existing-data integrity checks relevant to 0019                            */
/* -------------------------------------------------------------------------- */

/* Execute this section only after section 1 confirms all four tables exist. */

SELECT 'jobs.current_job_version_id references the same job and a published version' AS check_name,
       count(*) AS violation_count,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM public.jobs AS j
LEFT JOIN public.job_versions AS v ON v.id = j.current_job_version_id
WHERE j.current_job_version_id IS NOT NULL
  AND (v.id IS NULL OR v.job_id <> j.id OR v.published_at IS NULL);
/* Expected: violation_count = 0. This is the relationship required when 0019
   clones a current published version. */

SELECT 'published jobs have a current published version' AS check_name,
       count(*) AS violation_count,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM public.jobs AS j
LEFT JOIN public.job_versions AS v ON v.id = j.current_job_version_id
WHERE j.status = 'published'
  AND (j.current_job_version_id IS NULL OR v.id IS NULL OR v.published_at IS NULL);
/* Expected: zero. */

SELECT 'job versions have valid parent jobs and unique version numbers' AS check_name,
       count(*) AS violation_count,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM public.job_versions AS v
LEFT JOIN public.jobs AS j ON j.id = v.job_id
WHERE j.id IS NULL
   OR v.version_number < 1
   OR EXISTS (
       SELECT 1 FROM public.job_versions AS duplicate
       WHERE duplicate.job_id = v.job_id
         AND duplicate.version_number = v.version_number
         AND duplicate.id <> v.id
   );
/* Expected: zero. The unique constraint should enforce this, but the query
   also exposes legacy corruption or constraint drift. */

SELECT 'published version fields and thresholds are internally complete' AS check_name,
       count(*) AS violation_count,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM public.job_versions AS v
WHERE (v.published_at IS NULL AND v.published_by IS NOT NULL)
   OR (v.published_at IS NOT NULL AND v.published_by IS NULL)
   OR (v.published_at IS NOT NULL AND v.min_evidence_coverage_percent IS NULL)
   OR v.threshold_shortlist_min NOT BETWEEN 0 AND 100
   OR v.threshold_maybe_min NOT BETWEEN 0 AND 100
   OR v.threshold_maybe_min > v.threshold_shortlist_min
   OR v.version_number < 1;
/* Expected: zero. */

SELECT 'job criteria and questions have existing parents' AS check_name,
       count(*) AS violation_count,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
  SELECT c.id
  FROM public.job_criteria AS c
  LEFT JOIN public.job_versions AS v ON v.id = c.job_version_id
  WHERE v.id IS NULL
  UNION ALL
  SELECT q.id
  FROM public.job_questions AS q
  LEFT JOIN public.job_versions AS v ON v.id = q.job_version_id
  WHERE v.id IS NULL
) AS orphaned;
/* Expected: zero. */

/* -------------------------------------------------------------------------- */
/* 8. Legacy question-option audit                                               */
/* -------------------------------------------------------------------------- */

SELECT q.id AS question_id,
       q.job_version_id,
       q.question_key,
       q.question_type,
       q.options,
       CASE
         WHEN q.question_type = 'dropdown'
          AND (q.options IS NULL
            OR pg_catalog.jsonb_typeof(q.options) <> 'array'
            OR pg_catalog.jsonb_array_length(q.options) = 0
            OR EXISTS (
                 SELECT 1
                 FROM pg_catalog.jsonb_array_elements(q.options) AS option(value)
                 WHERE pg_catalog.jsonb_typeof(option.value) <> 'string'
                    OR pg_catalog.btrim(option.value #>> '{}') = ''
               ))
           THEN 'FAIL_MALFORMED_DROPDOWN_OPTIONS'
         WHEN q.question_type <> 'dropdown'
          AND q.options IS NOT NULL
          AND pg_catalog.jsonb_typeof(q.options) <> 'null'
           THEN 'WARNING_OPTIONS_ON_NON_DROPDOWN'
         ELSE 'PASS'
       END AS result
FROM public.job_questions AS q
WHERE (q.question_type = 'dropdown'
       AND (q.options IS NULL
         OR pg_catalog.jsonb_typeof(q.options) <> 'array'
         OR pg_catalog.jsonb_array_length(q.options) = 0
         OR EXISTS (
              SELECT 1
              FROM pg_catalog.jsonb_array_elements(q.options) AS option(value)
              WHERE pg_catalog.jsonb_typeof(option.value) <> 'string'
                 OR pg_catalog.btrim(option.value #>> '{}') = ''
            )))
   OR (q.question_type <> 'dropdown'
       AND q.options IS NOT NULL
       AND pg_catalog.jsonb_typeof(q.options) <> 'null')
ORDER BY q.job_version_id, q.sort_order, q.id;
/* Expected: no rows. A dropdown failure is a migration-blocking data finding:
   0019 clones options verbatim and its payload validator requires a non-empty
   array of non-empty strings. Non-dropdown options are a warning because the
   validator rejects non-null/non-JSON-null options when an edited payload is
   submitted, even though cloning alone would copy them. */

/* -------------------------------------------------------------------------- */
/* Evidence boundary                                                           */
/* -------------------------------------------------------------------------- */

SELECT 'PRE-FLIGHT IS NOT AN APPLICATION ASSERTION' AS status,
       'This report inspects live objects and data only; it does not prove that migration 0019 has been applied.' AS interpretation;
