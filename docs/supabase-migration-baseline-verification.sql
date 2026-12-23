/*
  XK Recruiter Dashboard
  Read-only production verification for Supabase migrations 0001--0017.

  Run this script only with a read-only database connection. Every statement is
  a catalog or data-inspection SELECT. This file intentionally contains no
  INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, GRANT, REVOKE, RPC invocation,
  or migration-history modification.

  Scope deliberately excludes 0018_application_deletion_workflow.sql.

  Interpretation:
    - A row in an "expected" query proves that the named catalog object exists.
    - Definition/configuration output must still be compared with the local SQL;
      a matching name alone does not prove equivalence.
    - A missing row is evidence of a possible mismatch, not proof that a manual
      equivalent does not exist under another name or in another schema.
    - Data checks prove current data satisfies the inspected predicate only.
      They cannot prove historical application of a migration.
    - This script cannot prove that an old deployed application, worker, script,
      or external client no longer calls a legacy function.
*/

/* -------------------------------------------------------------------------- */
/* 0. Audit context and migration-ledger availability                         */
/* -------------------------------------------------------------------------- */

SELECT current_database() AS database_name,
       current_user AS executing_role,
       current_schema() AS current_schema,
       now() AS inspected_at;
/* Expected: the operator confirms this is the intended production database and
   read-only role. Proves connection context only; it does not prove schema. */

SELECT n.nspname AS schema_name,
       c.relname AS relation_name,
       c.relkind,
       c.relacl
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'supabase_migrations'
  AND c.relname = 'schema_migrations';
/* Expected: normally one schema_migrations relation. If absent, the blank
   migration-history display cannot be interpreted as an empty database. This
   check only reports availability; do not infer history from absence. */

/* If the preceding query shows the relation exists, run this separate SELECT
   to inspect its contents. It is intentionally not included unguarded because
   a missing relation would abort an otherwise useful read-only report:

   SELECT * FROM supabase_migrations.schema_migrations ORDER BY version;

   The ledger records migration bookkeeping, not proof that manually executed
   SQL exactly matches the checked-in definitions. */

/* -------------------------------------------------------------------------- */
/* 0001 -- foundation helpers                                                 */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('reference_counters'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind,
       c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace
 AND c.relname = e.table_name;
/* Expected: reference_counters is a public ordinary table. */

SELECT c.table_schema, c.table_name, c.column_name, c.ordinal_position,
       c.data_type, c.udt_schema, c.udt_name, c.is_nullable, c.column_default
FROM information_schema.columns AS c
WHERE c.table_schema = 'public'
  AND c.table_name = 'reference_counters'
ORDER BY c.ordinal_position;
/* Expected: compare all returned columns, types, nullability, and defaults to
   0001. This proves the visible column contract only; comments and expression
   semantics still require comparison with the migration. */

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       p.proconfig AS configuration,
       p.proacl AS acl,
       pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('set_updated_at', 'allocate_reference_number',
                    'generate_job_ref', 'generate_application_ref')
ORDER BY p.proname, p.oid::regprocedure::text;
/* Expected: each 0001 helper exists with the local argument/return contract;
   SECURITY DEFINER, search_path configuration, owner, ACL, and full body are
   returned for direct comparison. */

/* -------------------------------------------------------------------------- */
/* 0002 -- profiles and agency                                                 */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('profiles'), ('agency_settings'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relforcerowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace
 AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT c.table_name, c.column_name, c.ordinal_position, c.data_type,
       c.udt_name, c.is_nullable, c.column_default
FROM information_schema.columns AS c
WHERE c.table_schema = 'public'
  AND c.table_name IN ('profiles', 'agency_settings')
ORDER BY c.table_name, c.ordinal_position;
/* Expected: compare complete returned definitions with 0002, including the
   profile/auth.users relationship and singleton agency key. */

SELECT n.nspname AS schema_name, cls.relname AS table_name,
       con.conname AS constraint_name, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS cls ON cls.oid = con.conrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = cls.relnamespace
WHERE n.nspname = 'public'
  AND cls.relname IN ('profiles', 'agency_settings')
ORDER BY cls.relname, con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('profiles', 'agency_settings')
ORDER BY tablename, indexname;

SELECT tg.tgrelid::regclass AS table_name,
       tg.tgname AS trigger_name,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition,
       NOT tg.tgenabled IN ('D') AS enabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid IN ('public.profiles'::regclass,
                     'public.agency_settings'::regclass)
  AND NOT tg.tgisinternal
ORDER BY tg.tgrelid::regclass::text, tg.tgname;
/* Expected: timestamp-maintenance triggers and the constraints/indexes in
   0002. These outputs prove catalog configuration, not historical origin. */

/* -------------------------------------------------------------------------- */
/* 0003 -- jobs and versions                                                   */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('jobs'), ('job_versions'),
                                     ('job_criteria'), ('job_questions'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT table_name, column_name, ordinal_position, data_type, udt_name,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('jobs', 'job_versions', 'job_criteria', 'job_questions')
ORDER BY table_name, ordinal_position;

SELECT cls.relname AS table_name, con.conname, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS cls ON cls.oid = con.conrelid
WHERE cls.relnamespace = 'public'::regnamespace
  AND cls.relname IN ('jobs', 'job_versions', 'job_criteria', 'job_questions')
ORDER BY cls.relname, con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('jobs', 'job_versions', 'job_criteria', 'job_questions')
ORDER BY tablename, indexname;

SELECT tg.tgrelid::regclass AS table_name, tg.tgname,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition,
       tg.tgenabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid::regclass::text IN ('public.jobs', 'public.job_versions',
                                    'public.job_criteria', 'public.job_questions')
  AND NOT tg.tgisinternal
ORDER BY 1, 2;

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('validate_job_version_publication',
                    'guard_published_job_version',
                    'guard_published_job_child', 'guard_current_job_version',
                    'publish_job_version')
ORDER BY p.proname, p.oid::regprocedure::text;
/* Expected: all four tables, publication constraints/indexes/triggers, and
   the five named functions match 0003. */

/* -------------------------------------------------------------------------- */
/* 0004 -- candidates and applications                                         */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('candidates'), ('applications'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT table_name, column_name, ordinal_position, data_type, udt_name,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name IN ('candidates', 'applications')
ORDER BY table_name, ordinal_position;

SELECT cls.relname AS table_name, con.conname, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS cls ON cls.oid = con.conrelid
WHERE cls.relnamespace = 'public'::regnamespace
  AND cls.relname IN ('candidates', 'applications')
ORDER BY cls.relname, con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public' AND tablename IN ('candidates', 'applications')
ORDER BY tablename, indexname;

SELECT tg.tgrelid::regclass AS table_name, tg.tgname,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition, tg.tgenabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid::regclass::text IN ('public.candidates', 'public.applications')
  AND NOT tg.tgisinternal
ORDER BY 1, 2;

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('validate_application_job_version', 'create_application')
ORDER BY p.proname, p.oid::regprocedure::text;

/* -------------------------------------------------------------------------- */
/* 0005 -- CV versions, answers, and consent                                  */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('cv_versions'), ('application_answers'),
                                     ('consent_records'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT table_name, column_name, ordinal_position, data_type, udt_name,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('cv_versions', 'application_answers', 'consent_records')
ORDER BY table_name, ordinal_position;

SELECT cls.relname AS table_name, con.conname, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS cls ON cls.oid = con.conrelid
WHERE cls.relnamespace = 'public'::regnamespace
  AND cls.relname IN ('cv_versions', 'application_answers', 'consent_records')
ORDER BY cls.relname, con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('cv_versions', 'application_answers', 'consent_records')
ORDER BY tablename, indexname;

SELECT tg.tgrelid::regclass AS table_name, tg.tgname,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition, tg.tgenabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid::regclass::text IN ('public.cv_versions',
                                    'public.application_answers',
                                    'public.consent_records')
  AND NOT tg.tgisinternal
ORDER BY 1, 2;

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('validate_application_answer_job_version',
                    'validate_consent_application_candidate',
                    'guard_consent_record_immutability', 'replace_cv_version',
                    'record_application_answer', 'record_consent',
                    'record_cv_extraction_result')
ORDER BY p.proname, p.oid::regprocedure::text;

/* -------------------------------------------------------------------------- */
/* 0006 -- assessments and overrides                                           */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('assessments'), ('assessment_overrides'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT table_name, column_name, ordinal_position, data_type, udt_name,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('assessments', 'assessment_overrides')
ORDER BY table_name, ordinal_position;

SELECT cls.relname AS table_name, con.conname, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS cls ON cls.oid = con.conrelid
WHERE cls.relnamespace = 'public'::regnamespace
  AND cls.relname IN ('assessments', 'assessment_overrides')
ORDER BY cls.relname, con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('assessments', 'assessment_overrides')
ORDER BY tablename, indexname;

SELECT tg.tgrelid::regclass AS table_name, tg.tgname,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition, tg.tgenabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid::regclass::text IN ('public.assessments',
                                    'public.assessment_overrides')
  AND NOT tg.tgisinternal
ORDER BY 1, 2;

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('create_assessment', 'persist_assessment_result',
                    'assessments_guard_update', 'transition_assessment',
                    'assessments_prevent_delete', 'create_assessment_override',
                    'assessment_overrides_prevent_change')
ORDER BY p.proname, p.oid::regprocedure::text;
/* Expected: the original four-argument override signature exists at this
   historical stage only if the inspection is being compared with 0006/0013;
   the final-state check appears in 0016/0017 below. */

/* -------------------------------------------------------------------------- */
/* 0007 -- history and audit                                                   */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('application_status_history'),
                                     ('assignment_history'), ('activity_logs'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT table_name, column_name, ordinal_position, data_type, udt_name,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('application_status_history', 'assignment_history',
                     'activity_logs')
ORDER BY table_name, ordinal_position;

SELECT cls.relname AS table_name, con.conname, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS cls ON cls.oid = con.conrelid
WHERE cls.relnamespace = 'public'::regnamespace
  AND cls.relname IN ('application_status_history', 'assignment_history',
                      'activity_logs')
ORDER BY cls.relname, con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('application_status_history', 'assignment_history',
                    'activity_logs')
ORDER BY tablename, indexname;

SELECT tg.tgrelid::regclass AS table_name, tg.tgname,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition, tg.tgenabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid::regclass::text IN ('public.application_status_history',
                                    'public.assignment_history',
                                    'public.activity_logs')
  AND NOT tg.tgisinternal
ORDER BY 1, 2;

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('history_audit_validate_metadata',
                    'history_audit_validate_entity',
                    'history_audit_insert_activity',
                    'application_history_and_activity_after_insert',
                    'history_audit_prevent_change', 'change_application_status',
                    'assign_application', 'system_assign_application')
ORDER BY p.proname, p.oid::regprocedure::text;

/* -------------------------------------------------------------------------- */
/* 0008 -- processing jobs                                                     */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('processing_jobs'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name;

SELECT table_name, column_name, ordinal_position, data_type, udt_name,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'processing_jobs'
ORDER BY ordinal_position;

SELECT con.conname, con.contype, pg_get_constraintdef(con.oid, true) AS definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
WHERE con.conrelid = 'public.processing_jobs'::regclass
ORDER BY con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public' AND tablename = 'processing_jobs'
ORDER BY indexname;

SELECT tg.tgname, pg_get_triggerdef(tg.oid, true) AS trigger_definition,
       tg.tgenabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid = 'public.processing_jobs'::regclass
  AND NOT tg.tgisinternal;

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('processing_jobs_retry_delay',
                    'processing_jobs_reconcile_entity_terminal',
                    'processing_jobs_recover_one', 'enqueue_processing_job',
                    'recover_expired_processing_jobs', 'claim_processing_jobs',
                    'renew_processing_job_lease', 'complete_processing_job',
                    'retry_processing_job', 'fail_processing_job')
ORDER BY p.proname, p.oid::regprocedure::text;

SELECT count(*) FILTER (WHERE idempotency_key IS NULL) AS null_keys,
       count(*) AS row_count,
       count(DISTINCT idempotency_key) AS distinct_keys
FROM public.processing_jobs;
/* Expected: null_keys = 0 and row_count = distinct_keys if the unique queue
   idempotency contract is satisfied. This is a current-data check only. */

/* -------------------------------------------------------------------------- */
/* 0009 -- integration synchronization                                         */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('integration_destinations'),
                                     ('integration_sync_tasks'),
                                     ('integration_sync_attempts'),
                                     ('integration_sync_reconciliations'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relforcerowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT table_name, column_name, ordinal_position, data_type, udt_name,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('integration_destinations', 'integration_sync_tasks',
                     'integration_sync_attempts',
                     'integration_sync_reconciliations')
ORDER BY table_name, ordinal_position;

SELECT cls.relname AS table_name, con.conname, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS cls ON cls.oid = con.conrelid
WHERE cls.relnamespace = 'public'::regnamespace
  AND cls.relname IN ('integration_destinations', 'integration_sync_tasks',
                      'integration_sync_attempts',
                      'integration_sync_reconciliations')
ORDER BY cls.relname, con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('integration_destinations', 'integration_sync_tasks',
                    'integration_sync_attempts',
                    'integration_sync_reconciliations')
ORDER BY tablename, indexname;

SELECT tg.tgrelid::regclass AS table_name, tg.tgname,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition, tg.tgenabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid::regclass::text IN ('public.integration_destinations',
                                    'public.integration_sync_tasks',
                                    'public.integration_sync_attempts',
                                    'public.integration_sync_reconciliations')
  AND NOT tg.tgisinternal
ORDER BY 1, 2;

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('integration_sync_set_updated_at',
                    'integration_sync_prevent_snapshot_change',
                    'integration_destination_guard_reference',
                    'create_integration_destination',
                    'update_integration_destination',
                    'deactivate_integration_destination',
                    'integration_sync_prevent_history_change',
                    'integration_sync_validate_payload',
                    'integration_sync_jcs_sha256',
                    'integration_sync_approved_operation_key',
                    'integration_sync_require_admin',
                    'read_integration_sync_approval_source',
                    'integration_sync_audit_insert',
                    'request_integration_sync', 'approve_integration_sync',
                    'reject_integration_sync', 'claim_integration_sync_tasks',
                    'renew_integration_sync_lease',
                    'prepare_integration_sync_attempt',
                    'start_integration_sync_attempt',
                    'complete_integration_sync_attempt',
                    'reconcile_integration_sync',
                    'recover_expired_integration_sync_task',
                    'run_expired_integration_sync_recovery')
ORDER BY p.proname, p.oid::regprocedure::text;

SELECT extname, extversion
FROM pg_catalog.pg_extension
WHERE extname = 'pg_cron'
UNION ALL
SELECT 'pg_cron' AS extname, NULL::text AS extversion
WHERE NOT EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron');
/* Expected: pg_cron is present only if the deployment intentionally installed
   it. The local migration requested it, but this query cannot prove that its
   scheduler identity/configuration is operational. */

/* -------------------------------------------------------------------------- */
/* 0010 -- email tasks and dispatch intents                                    */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (VALUES ('email_tasks'), ('email_dispatch_intents'))
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind, c.relrowsecurity, c.relforcerowsecurity, c.relacl
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT table_name, column_name, ordinal_position, data_type, udt_name,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('email_tasks', 'email_dispatch_intents')
ORDER BY table_name, ordinal_position;

SELECT cls.relname AS table_name, con.conname, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS cls ON cls.oid = con.conrelid
WHERE cls.relnamespace = 'public'::regnamespace
  AND cls.relname IN ('email_tasks', 'email_dispatch_intents')
ORDER BY cls.relname, con.conname;

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('email_tasks', 'email_dispatch_intents')
ORDER BY tablename, indexname;

SELECT tg.tgrelid::regclass AS table_name, tg.tgname,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition, tg.tgenabled
FROM pg_catalog.pg_trigger AS tg
WHERE tg.tgrelid::regclass::text IN ('public.email_tasks',
                                    'public.email_dispatch_intents')
  AND NOT tg.tgisinternal
ORDER BY 1, 2;

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('email_dispatch_intents_validate_parent',
                    'email_dispatch_intents_guard_identity',
                    'create_email_task', 'approve_email_task',
                    'cancel_email_task', 'claim_email_tasks',
                    'renew_email_task_lease', 'create_email_dispatch_intent',
                    'record_email_dispatch_outcome', 'retry_email_task',
                    'recover_expired_email_dispatch_intents',
                    'reconcile_email_dispatch_intent')
ORDER BY p.proname, p.oid::regprocedure::text;

/* -------------------------------------------------------------------------- */
/* 0011 -- authentication profile lookup                                       */
/* -------------------------------------------------------------------------- */

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname = 'read_profile_for_auth_user';
/* Expected: exactly the local 0011 signature and a definition that performs
   the narrow profile lookup. Inspect ACL and SECURITY DEFINER settings rather
   than accepting the function name alone. */

/* -------------------------------------------------------------------------- */
/* 0012 -- dashboard metrics and read RPCs                                    */
/* -------------------------------------------------------------------------- */

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('read_dashboard_metrics', 'list_dashboard_jobs',
                    'read_dashboard_job', 'list_dashboard_applications',
                    'read_dashboard_application', 'list_active_recruiters')
ORDER BY p.proname, p.oid::regprocedure::text;
/* Expected: one current definition for each local 0012/0014/0015 read RPC
   signature. Multiple rows for read_dashboard_application are a conflict to
   investigate, not proof that either definition is correct. */

/* -------------------------------------------------------------------------- */
/* 0013 -- secure assessment override authorization                            */
/* -------------------------------------------------------------------------- */

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname = 'create_assessment_override'
ORDER BY p.oid::regprocedure::text;
/* Expected at the final 0017 state: only the five-argument function should be
   present. At an intermediate 0016 state, both overloads can exist. Compare the
   returned body and grants with 0013 and 0016; a name/signature match is not
   sufficient. */

/* -------------------------------------------------------------------------- */
/* 0014 and 0015 -- application-detail read projection                         */
/* -------------------------------------------------------------------------- */

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.proconfig, p.proacl, pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname = 'read_dashboard_application';
/* Expected: the final definition includes the assessment history and scoped
   assignment-history identity projection from 0014/0015. PostgreSQL's catalog
   cannot say which migration supplied a definition; compare the full returned
   pg_get_functiondef output with the local files. */

/* -------------------------------------------------------------------------- */
/* 0016 -- assessment override idempotency                                     */
/* -------------------------------------------------------------------------- */

SELECT c.table_schema, c.table_name, c.column_name, c.data_type, c.udt_name,
       c.is_nullable, c.column_default
FROM information_schema.columns AS c
WHERE c.table_schema = 'public'
  AND c.table_name = 'assessment_overrides'
  AND c.column_name = 'idempotency_key';
/* Expected: exactly one row, type uuid, is_nullable = NO, and a default
   equivalent to pg_catalog.gen_random_uuid(). This proves column metadata only. */

SELECT con.conname, con.contype, con.convalidated,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       idx.relname AS backing_index,
       pg_get_indexdef(idx.oid) AS backing_index_definition
FROM pg_catalog.pg_constraint AS con
LEFT JOIN pg_catalog.pg_class AS idx ON idx.oid = con.conindid
WHERE con.conrelid = 'public.assessment_overrides'::regclass
  AND (con.conname = 'assessment_overrides_idempotency_key_key'
       OR pg_get_constraintdef(con.oid, true) ILIKE '%idempotency_key%')
ORDER BY con.conname;
/* Expected: validated UNIQUE (idempotency_key) constraint and a unique backing
   index. The constraint and index must be inspected for exact column order and
   predicate; an unrelated unique index is not equivalent. */

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
  AND tablename = 'assessment_overrides'
  AND (indexname ILIKE '%idempotency%' OR indexdef ILIKE '%idempotency_key%');

SELECT p.oid::regprocedure AS function_signature,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef,
       p.proconfig,
       p.proacl,
       pg_get_functiondef(p.oid) AS definition,
       (pg_get_functiondef(p.oid) ILIKE '%ON CONFLICT (idempotency_key)%')
         AS contains_concurrent_replay_guard,
       (pg_get_functiondef(p.oid) ILIKE '%p_idempotency_key%')
         AS contains_request_key_parameter,
       (pg_get_functiondef(p.oid) ILIKE '%RETURN v_existing%')
         AS contains_replay_return
FROM pg_catalog.pg_proc AS p
WHERE p.oid = 'public.create_assessment_override(uuid,text,text,uuid,uuid)'::regprocedure;
/* Expected: one five-argument function; the body should include the local
   exact-replay checks, lock/recheck path, conflict handling, and service-role
   boundary. Text markers are triage aids, not a proof of semantic equivalence;
   compare the complete definition returned above with 0016. */

SELECT count(*) FILTER (WHERE idempotency_key IS NULL) AS null_key_count,
       count(*) AS row_count,
       count(DISTINCT idempotency_key) AS distinct_key_count
FROM public.assessment_overrides;

SELECT idempotency_key, count(*) AS duplicate_count
FROM public.assessment_overrides
GROUP BY idempotency_key
HAVING count(*) > 1
ORDER BY duplicate_count DESC, idempotency_key;
/* Expected: null_key_count = 0 and no duplicate rows. If the unique constraint
   exists, duplicates cannot normally be present; the query is still useful for
   evidence and for detecting catalog/data anomalies. */

SELECT ao.idempotency_key,
       count(*) AS row_count,
       count(DISTINCT (ao.assessment_id, ao.application_id, ao.decision,
                       ao.reason, ao.decided_by)) AS semantic_variants
FROM public.assessment_overrides AS ao
GROUP BY ao.idempotency_key
HAVING count(*) > 1 OR count(DISTINCT (ao.assessment_id, ao.application_id,
                                       ao.decision, ao.reason, ao.decided_by)) > 1;
/* Expected: zero rows. This is a current-data semantic check, not proof that
   the RPC has always enforced the replay contract. */

/* -------------------------------------------------------------------------- */
/* 0017 -- legacy assessment override RPC removal                              */
/* -------------------------------------------------------------------------- */

SELECT CASE
         WHEN to_regprocedure('public.create_assessment_override(uuid,text,text,uuid)')
              IS NULL THEN 'LEGACY_SIGNATURE_ABSENT'
         ELSE 'LEGACY_SIGNATURE_PRESENT'
       END AS legacy_rpc_status,
       to_regprocedure('public.create_assessment_override(uuid,text,text,uuid)')
         AS legacy_signature,
       to_regprocedure('public.create_assessment_override(uuid,text,text,uuid,uuid)')
         AS idempotent_signature;
/* Expected after 0017: LEGACY_SIGNATURE_ABSENT and a non-null five-argument
   idempotent_signature. This proves current catalog absence/presence only; it
   cannot prove that deployed callers have stopped using the old overload. */

SELECT p.oid::regprocedure AS function_signature,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef, p.proconfig, p.proacl,
       pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname = 'create_assessment_override'
ORDER BY p.oid::regprocedure::text;
/* Expected final state: exactly one row, with the five-argument identity
   signature. Any four-argument row is direct evidence that 0017 is not
   reflected, although a missing row still does not prove historical origin. */

/* -------------------------------------------------------------------------- */
/* Cross-migration: complete table/column and dependency inventory             */
/* -------------------------------------------------------------------------- */

WITH expected(table_name) AS (
  VALUES
    ('reference_counters'), ('profiles'), ('agency_settings'),
    ('jobs'), ('job_versions'), ('job_criteria'), ('job_questions'),
    ('candidates'), ('applications'), ('cv_versions'),
    ('application_answers'), ('consent_records'), ('assessments'),
    ('assessment_overrides'), ('application_status_history'),
    ('assignment_history'), ('activity_logs'), ('processing_jobs'),
    ('integration_destinations'), ('integration_sync_tasks'),
    ('integration_sync_attempts'), ('integration_sync_reconciliations'),
    ('email_tasks'), ('email_dispatch_intents')
)
SELECT e.table_name,
       CASE WHEN c.oid IS NULL THEN 'MISSING' ELSE 'PRESENT' END AS result,
       c.relkind
FROM expected AS e
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = 'public'::regnamespace AND c.relname = e.table_name
ORDER BY e.table_name;

SELECT table_name, column_name, data_type, udt_name, is_nullable,
       column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN (
    'reference_counters', 'profiles', 'agency_settings', 'jobs',
    'job_versions', 'job_criteria', 'job_questions', 'candidates',
    'applications', 'cv_versions', 'application_answers', 'consent_records',
    'assessments', 'assessment_overrides', 'application_status_history',
    'assignment_history', 'activity_logs', 'processing_jobs',
    'integration_destinations', 'integration_sync_tasks',
    'integration_sync_attempts', 'integration_sync_reconciliations',
    'email_tasks', 'email_dispatch_intents'
  )
ORDER BY table_name, ordinal_position;
/* Expected: no missing expected tables and complete column output for manual
   comparison. This is the broadest schema inventory in the script. */

SELECT con.conrelid::regclass AS table_name,
       con.conname, con.contype,
       pg_get_constraintdef(con.oid, true) AS constraint_definition,
       con.convalidated
FROM pg_catalog.pg_constraint AS con
WHERE con.connamespace = 'public'::regnamespace
ORDER BY con.conrelid::regclass::text, con.conname;
/* Expected: all local PK/FK/UNIQUE/CHECK constraints appear, are validated, and
   match the local files. This also exposes unexpected constraints introduced by
   manual SQL. */

SELECT n.nspname AS schema_name, c.relname AS table_name,
       c.relkind, c.relpersistence, c.relrowsecurity, c.relforcerowsecurity,
       c.relreplident, c.relacl
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
ORDER BY c.relname;
/* Expected: compare all public tables/views with the expected object list. Any
   additional table or view may be a manual object, a future feature, or an
   unrelated object and needs classification before baselining. */

SELECT c.oid::regclass AS table_name,
       a.attnum, a.attname, format_type(a.atttypid, a.atttypmod) AS data_type,
       a.attnotnull, pg_get_expr(d.adbin, d.adrelid) AS column_default
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.oid
LEFT JOIN pg_catalog.pg_attrdef AS d
  ON d.adrelid = a.attrelid AND d.adnum = a.attnum
WHERE n.nspname = 'public'
  AND c.relkind IN ('r', 'p')
  AND a.attnum > 0 AND NOT a.attisdropped
ORDER BY c.oid::regclass::text, a.attnum;

/* -------------------------------------------------------------------------- */
/* Cross-migration: indexes and partial/unique definitions                     */
/* -------------------------------------------------------------------------- */

SELECT schemaname, tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public'
ORDER BY tablename, indexname;
/* Expected: every index named by 0002--0010 is present with matching columns,
   uniqueness, order, INCLUDE columns, and predicates. This output also reveals
   unexpected manually-created indexes. */

SELECT n.nspname AS schema_name, t.relname AS table_name,
       i.relname AS index_name, ix.indisunique, ix.indisprimary,
       ix.indisvalid, ix.indisready, ix.indpred IS NOT NULL AS is_partial,
       pg_get_expr(ix.indpred, ix.indrelid) AS predicate,
       pg_get_indexdef(i.oid) AS index_definition
FROM pg_catalog.pg_index AS ix
JOIN pg_catalog.pg_class AS i ON i.oid = ix.indexrelid
JOIN pg_catalog.pg_class AS t ON t.oid = ix.indrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = t.relnamespace
WHERE n.nspname = 'public'
ORDER BY t.relname, i.relname;
/* Expected: all indexes valid/ready. Pay particular attention to
   cv_versions_one_current_idx, processing_jobs_idempotency_key_uq, the
   integration active-operation indexes, email active-task indexes, and the
   0016 assessment-overrides unique index. */

/* -------------------------------------------------------------------------- */
/* Cross-migration: triggers, RLS, policies, privileges, and sequences          */
/* -------------------------------------------------------------------------- */

SELECT tg.tgrelid::regclass AS table_name, tg.tgname,
       tg.tgenabled, tg.tgisinternal,
       pg_get_triggerdef(tg.oid, true) AS trigger_definition
FROM pg_catalog.pg_trigger AS tg
JOIN pg_catalog.pg_class AS c ON c.oid = tg.tgrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND NOT tg.tgisinternal
ORDER BY tg.tgrelid::regclass::text, tg.tgname;
/* Expected: all migration-defined timestamp, guard, validation, and append-only
   triggers are enabled and their definitions match the local SQL. */

SELECT n.nspname AS schema_name, c.relname AS table_name,
       c.relrowsecurity, c.relforcerowsecurity,
       COALESCE(jsonb_agg(
         jsonb_build_object('policy', pol.policyname,
                            'command', pol.cmd,
                            'roles', pol.roles,
                            'using', pol.qual,
                            'check', pol.with_check)
       ) FILTER (WHERE pol.policyname IS NOT NULL), '[]'::jsonb) AS policies
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
LEFT JOIN pg_catalog.pg_policies AS pol
  ON pol.schemaname = n.nspname AND pol.tablename = c.relname
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
GROUP BY n.nspname, c.relname, c.relrowsecurity, c.relforcerowsecurity
ORDER BY c.relname;
/* Expected: 0009 and 0010 tables have the RLS enablement stated by the local
   migrations. The migrations may intentionally have zero policies; verify that
   result against the files. Unexpected policies are schema drift. */

SELECT grantor, grantee, table_schema, table_name, privilege_type,
       is_grantable
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND table_name IN (
    'reference_counters', 'profiles', 'agency_settings', 'jobs',
    'job_versions', 'job_criteria', 'job_questions', 'candidates',
    'applications', 'cv_versions', 'application_answers', 'consent_records',
    'assessments', 'assessment_overrides', 'application_status_history',
    'assignment_history', 'activity_logs', 'processing_jobs',
    'integration_destinations', 'integration_sync_tasks',
    'integration_sync_attempts', 'integration_sync_reconciliations',
    'email_tasks', 'email_dispatch_intents'
  )
ORDER BY table_name, grantee, privilege_type;
/* Expected: compare the restrictive table privileges and any service_role
   grants with each migration. information_schema may omit privileges invisible
   to the executing role; raw relacl output above is a useful cross-check. */

SELECT n.nspname AS schema_name, c.relname AS object_name,
       'table' AS object_type,
       CASE WHEN x.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(x.grantee) END AS grantee,
       x.privilege_type, x.is_grantable
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) AS x
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
UNION ALL
SELECT n.nspname, p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
       'function',
       CASE WHEN x.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(x.grantee) END,
       x.privilege_type, x.is_grantable
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) AS x
WHERE n.nspname = 'public'
ORDER BY object_type, object_name, grantee, privilege_type;
/* Expected: complete raw ACL evidence for detecting grants/revokes that
   information_schema does not expose. */

SELECT sequence_schema, sequence_name, data_type, start_value,
       minimum_value, maximum_value, increment, cycle_option
FROM information_schema.sequences
WHERE sequence_schema = 'public'
ORDER BY sequence_name;

SELECT n.nspname AS schema_name, c.relname AS sequence_name,
       c.relacl, pg_get_userbyid(c.relowner) AS owner
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'S'
ORDER BY c.relname;
/* Expected: compare any sequence output to migration defaults/identity
   definitions. UUID defaults and reference_counters are not automatically
   equivalent to a sequence. */

/* -------------------------------------------------------------------------- */
/* Cross-migration: function inventory, overloads, definitions, and owners     */
/* -------------------------------------------------------------------------- */

SELECT p.oid::regprocedure AS function_signature,
       p.proname,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_arguments(p.oid) AS arguments_with_defaults,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       p.provolatile, p.proparallel, p.proleakproof,
       p.proconfig AS configuration,
       p.proacl AS acl,
       pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
ORDER BY p.proname, p.oid::regprocedure::text;
/* Expected: compare this complete public function inventory with all CREATE,
   CREATE OR REPLACE, and DROP FUNCTION statements in 0001--0017. It exposes
   same-name overloads, owner/security/configuration drift, and body changes.
   It cannot identify when a definition was installed. */

WITH expected(name) AS (
  VALUES
    ('set_updated_at'), ('allocate_reference_number'),
    ('generate_job_ref'), ('generate_application_ref'),
    ('validate_job_version_publication'), ('guard_published_job_version'),
    ('guard_published_job_child'), ('guard_current_job_version'),
    ('publish_job_version'), ('validate_application_job_version'),
    ('create_application'), ('validate_application_answer_job_version'),
    ('validate_consent_application_candidate'),
    ('guard_consent_record_immutability'), ('replace_cv_version'),
    ('record_application_answer'), ('record_consent'),
    ('record_cv_extraction_result'), ('create_assessment'),
    ('persist_assessment_result'), ('assessments_guard_update'),
    ('transition_assessment'), ('assessments_prevent_delete'),
    ('create_assessment_override'), ('assessment_overrides_prevent_change'),
    ('history_audit_validate_metadata'), ('history_audit_validate_entity'),
    ('history_audit_insert_activity'),
    ('application_history_and_activity_after_insert'),
    ('history_audit_prevent_change'), ('change_application_status'),
    ('assign_application'), ('system_assign_application'),
    ('processing_jobs_retry_delay'),
    ('processing_jobs_reconcile_entity_terminal'),
    ('processing_jobs_recover_one'), ('enqueue_processing_job'),
    ('recover_expired_processing_jobs'), ('claim_processing_jobs'),
    ('renew_processing_job_lease'), ('complete_processing_job'),
    ('retry_processing_job'), ('fail_processing_job'),
    ('integration_sync_set_updated_at'),
    ('integration_sync_prevent_snapshot_change'),
    ('integration_destination_guard_reference'),
    ('create_integration_destination'), ('update_integration_destination'),
    ('deactivate_integration_destination'),
    ('integration_sync_prevent_history_change'),
    ('integration_sync_validate_payload'), ('integration_sync_jcs_sha256'),
    ('integration_sync_approved_operation_key'),
    ('integration_sync_require_admin'), ('read_integration_sync_approval_source'),
    ('integration_sync_audit_insert'), ('request_integration_sync'),
    ('approve_integration_sync'), ('reject_integration_sync'),
    ('claim_integration_sync_tasks'), ('renew_integration_sync_lease'),
    ('prepare_integration_sync_attempt'), ('start_integration_sync_attempt'),
    ('complete_integration_sync_attempt'), ('reconcile_integration_sync'),
    ('recover_expired_integration_sync_task'),
    ('run_expired_integration_sync_recovery'),
    ('email_dispatch_intents_validate_parent'),
    ('email_dispatch_intents_guard_identity'), ('create_email_task'),
    ('approve_email_task'), ('cancel_email_task'), ('claim_email_tasks'),
    ('renew_email_task_lease'), ('create_email_dispatch_intent'),
    ('record_email_dispatch_outcome'), ('retry_email_task'),
    ('recover_expired_email_dispatch_intents'),
    ('reconcile_email_dispatch_intent'), ('read_profile_for_auth_user'),
    ('read_dashboard_metrics'), ('list_dashboard_jobs'), ('read_dashboard_job'),
    ('list_dashboard_applications'), ('read_dashboard_application'),
    ('list_active_recruiters')
)
SELECT e.name,
       count(p.oid) AS matching_public_function_count,
       array_agg(p.oid::regprocedure::text ORDER BY p.oid::regprocedure::text)
         FILTER (WHERE p.oid IS NOT NULL) AS signatures
FROM expected AS e
LEFT JOIN pg_catalog.pg_proc AS p
  ON p.pronamespace = 'public'::regnamespace AND p.proname = e.name
GROUP BY e.name
ORDER BY e.name;
/* Expected: every expected function name has the expected number of overloads;
   use the detailed inventory and local files to validate exact signatures. */

/* -------------------------------------------------------------------------- */
/* Cross-migration: unexpected/conflicting names                                 */
/* -------------------------------------------------------------------------- */

SELECT p.oid::regprocedure AS signature,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef, p.proconfig, p.proacl
FROM pg_catalog.pg_proc AS p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname = 'create_assessment_override'
ORDER BY signature::text;
/* Expected final state: exactly one row, the five-argument function. */

SELECT c.relname AS table_name, i.relname AS index_name,
       ix.indisunique, ix.indisvalid,
       pg_get_indexdef(i.oid) AS index_definition
FROM pg_catalog.pg_index AS ix
JOIN pg_catalog.pg_class AS i ON i.oid = ix.indexrelid
JOIN pg_catalog.pg_class AS c ON c.oid = ix.indrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('assessment_overrides', 'processing_jobs',
                    'email_tasks', 'email_dispatch_intents',
                    'integration_sync_tasks',
                    'integration_sync_reconciliations')
ORDER BY c.relname, i.relname;
/* Expected: no duplicate/conflicting index definitions for the same required
   uniqueness predicate. This query flags candidates for manual review; it does
   not decide whether an extra index is harmful. */

/* -------------------------------------------------------------------------- */
/* Evidence boundary                                                            */
/* -------------------------------------------------------------------------- */

/* Catalog inspection can establish, at inspection time:
   - object existence, table columns/types/defaults/nullability;
   - PK/FK/UNIQUE/CHECK definitions and validation flags;
   - index uniqueness, validity, predicates, and definitions;
   - function signatures, return types, owners, SECURITY DEFINER, configuration,
     ACLs, and current stored definitions;
   - trigger definitions and enabled state;
   - RLS enablement and visible policy definitions;
   - visible privileges, ACLs, extensions, and sequences;
   - current data predicates relevant to 0016 uniqueness/idempotency.

   Additional evidence is still required for:
   - whether current catalog objects came from migrations 0001--0017 or manual
     SQL, and whether a historical intermediate state ever existed;
   - callers outside this database, especially before treating 0017 as safe;
   - Supabase deployment history when the migration ledger is blank or absent;
   - privileges/policies hidden from the inspecting role;
   - provider, scheduler, worker, backup, and external integration behavior;
   - exact semantic equivalence where a function body was manually rewritten.

   Do not label a migration VERIFIED merely because its expected names appear.
   Mark it VERIFIED only after the corresponding catalog output, definitions,
   privileges, data checks, and external evidence have all been compared and
   accepted by the release owner/DBA. */
