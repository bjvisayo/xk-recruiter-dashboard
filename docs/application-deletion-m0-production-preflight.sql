-- XK Recruiter Dashboard
-- M0 production preflight for the application deletion workflow
--
-- FINAL REVIEW ARTIFACT ONLY.
-- Every SQL block is NOT APPROVED FOR EXECUTION until manually approved.
-- All statements are intended to be read-only inspection statements.
-- No production state is asserted by this file. Missing objects, unavailable
-- catalog results, and unexpected values are production-preflight findings.

-- ============================================================================
-- M0.1 — Production migration history
-- ============================================================================

-- NOT APPROVED FOR EXECUTION.
-- Confirm the migration-history table and version column before execution.
SELECT version,
       name
FROM supabase_migrations.schema_migrations
ORDER BY version;

-- Interpretation:
-- Verify whether 0018 or an equivalent deletion migration is recorded. Missing
-- access, an unexplained 0018, or partial deletion objects blocks migration
-- number selection. Repository state cannot prove deployment history.

-- ============================================================================
-- M0.2 — Application schema, lifecycle, constraints and uniqueness
-- ============================================================================

-- NOT APPROVED FOR EXECUTION.
SELECT column_name,
       data_type,
       is_nullable,
       column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'applications'
ORDER BY ordinal_position;

-- NOT APPROVED FOR EXECUTION.
SELECT constraint_name,
       constraint_type
FROM information_schema.table_constraints
WHERE table_schema = 'public'
  AND table_name = 'applications'
ORDER BY constraint_name;

-- NOT APPROVED FOR EXECUTION.
SELECT c.conname AS constraint_name,
       pg_get_constraintdef(c.oid, true) AS definition,
       c.convalidated
FROM pg_constraint c
JOIN pg_class t
  ON t.oid = c.conrelid
JOIN pg_namespace n
  ON n.oid = t.relnamespace
WHERE n.nspname = 'public'
  AND t.relname = 'applications'
ORDER BY c.conname;

-- NOT APPROVED FOR EXECUTION.
SELECT indexname,
       indexdef
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename = 'applications'
ORDER BY indexname;

-- NOT APPROVED FOR EXECUTION.
-- Aggregate-only duplicate detection; no identifiers are returned.
SELECT count(*) AS duplicate_candidate_job_pairs,
       COALESCE(sum(application_count), 0)::bigint
         AS affected_application_rows
FROM (
  SELECT count(*)::bigint AS application_count
  FROM public.applications
  GROUP BY candidate_id, job_id
  HAVING count(*) > 1
) AS duplicate_pairs;

-- Interpretation:
-- The duplicate query must return zero for both aggregates before changing the
-- current candidate/job uniqueness design. Existing lifecycle columns,
-- deletion-related constraints, unexpected uniqueness objects, or duplicates
-- block progression and require data classification.

-- ============================================================================
-- M0.3 — Existing deletion objects, routines, triggers, indexes and constraints
-- ============================================================================

-- NOT APPROVED FOR EXECUTION.
-- Broad non-system schema inspection.
WITH inspected_schemas AS (
  SELECT oid,
         nspname
  FROM pg_namespace
  WHERE nspname <> 'information_schema'
    AND nspname NOT LIKE 'pg_%'
)
SELECT n.nspname AS schema_name,
       c.relname AS object_name,
       c.relkind,
       pg_get_userbyid(c.relowner) AS owner
FROM pg_class c
JOIN inspected_schemas n
  ON n.oid = c.relnamespace
WHERE c.relname ILIKE ANY
        (ARRAY['%deletion%', '%tombstone%', '%retention%'])
ORDER BY schema_name, object_name;

-- NOT APPROVED FOR EXECUTION.
-- Safe routine discovery. Aggregate entries remain discoverable; function
-- definitions are requested only for supported function/procedure kinds.
SELECT n.nspname AS routine_schema,
       p.proname AS routine_name,
       CASE p.prokind
         WHEN 'f' THEN 'FUNCTION'
         WHEN 'p' THEN 'PROCEDURE'
         WHEN 'a' THEN 'AGGREGATE'
         WHEN 'w' THEN 'WINDOW'
         ELSE p.prokind::text
       END AS routine_kind,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       CASE
         WHEN p.prokind IN ('f', 'w', 'p')
           THEN pg_get_functiondef(p.oid)
         ELSE NULL
       END AS definition
FROM pg_proc p
JOIN pg_namespace n
  ON n.oid = p.pronamespace
WHERE n.nspname <> 'information_schema'
  AND n.nspname NOT LIKE 'pg_%'
  AND (
    p.proname ILIKE ANY
      (ARRAY['%deletion%', '%tombstone%', '%retention%'])
    OR (
      p.prokind IN ('f', 'w', 'p')
      AND pg_get_functiondef(p.oid) ILIKE ANY
        (ARRAY['%deletion%', '%tombstone%', '%retention%'])
    )
  )
ORDER BY routine_schema, routine_name, routine_kind, arguments;

-- NOT APPROVED FOR EXECUTION.
-- Existing information_schema trigger inspection.
SELECT trigger_schema,
       event_object_table,
       trigger_name,
       event_manipulation,
       action_statement
FROM information_schema.triggers
WHERE trigger_schema <> 'information_schema'
  AND trigger_schema NOT LIKE 'pg_%'
  AND (
    event_object_table ILIKE ANY
      (ARRAY['%application%', '%deletion%', '%tombstone%', '%retention%'])
    OR trigger_name ILIKE ANY
      (ARRAY['%application%', '%deletion%', '%tombstone%', '%retention%'])
    OR action_statement ILIKE ANY
      (ARRAY['%application%', '%deletion%', '%tombstone%', '%retention%'])
  )
ORDER BY trigger_schema, event_object_table, trigger_name;

-- NOT APPROVED FOR EXECUTION.
-- Catalog-based trigger cross-check.
SELECT n.nspname AS schema_name,
       c.relname AS table_name,
       t.tgname AS trigger_name,
       CASE t.tgenabled
         WHEN 'O' THEN 'ORIGIN'
         WHEN 'D' THEN 'DISABLED'
         WHEN 'R' THEN 'REPLICA'
         WHEN 'A' THEN 'ALWAYS'
         ELSE t.tgenabled::text
       END AS trigger_enabled_state,
       pg_get_triggerdef(t.oid, true) AS trigger_definition
FROM pg_trigger t
JOIN pg_class c
  ON c.oid = t.tgrelid
JOIN pg_namespace n
  ON n.oid = c.relnamespace
WHERE NOT t.tgisinternal
  AND n.nspname <> 'information_schema'
  AND n.nspname NOT LIKE 'pg_%'
  AND (
    c.relname ILIKE ANY
      (ARRAY['%application%', '%deletion%', '%tombstone%', '%retention%'])
    OR t.tgname ILIKE ANY
      (ARRAY['%application%', '%deletion%', '%tombstone%', '%retention%'])
  )
ORDER BY schema_name, table_name, trigger_name;

-- NOT APPROVED FOR EXECUTION.
-- Index names and definitions containing deletion, tombstone or retention.
WITH inspected_schemas AS (
  SELECT oid,
         nspname
  FROM pg_namespace
  WHERE nspname <> 'information_schema'
    AND nspname NOT LIKE 'pg_%'
)
SELECT ns.nspname AS schema_name,
       tbl.relname AS table_name,
       idx.relname AS index_name,
       pg_get_userbyid(idx.relowner) AS index_owner,
       ix.indisunique,
       ix.indisprimary,
       ix.indisvalid,
       pg_get_indexdef(idx.oid) AS index_definition
FROM pg_index ix
JOIN pg_class idx
  ON idx.oid = ix.indexrelid
JOIN pg_class tbl
  ON tbl.oid = ix.indrelid
JOIN inspected_schemas ns
  ON ns.oid = tbl.relnamespace
WHERE idx.relname ILIKE ANY
        (ARRAY['%deletion%', '%tombstone%', '%retention%'])
   OR pg_get_indexdef(idx.oid) ILIKE ANY
        (ARRAY['%deletion%', '%tombstone%', '%retention%'])
ORDER BY schema_name, table_name, index_name;

-- NOT APPROVED FOR EXECUTION.
-- Constraints, including constraints attached to ordinary application tables.
WITH inspected_schemas AS (
  SELECT oid,
         nspname
  FROM pg_namespace
  WHERE nspname <> 'information_schema'
    AND nspname NOT LIKE 'pg_%'
)
SELECT ns.nspname AS schema_name,
       tbl.relname AS table_name,
       con.conname AS constraint_name,
       con.contype AS constraint_type,
       pg_get_userbyid(tbl.relowner) AS table_owner,
       pg_get_constraintdef(con.oid, true) AS constraint_definition
FROM pg_constraint con
JOIN pg_class tbl
  ON tbl.oid = con.conrelid
JOIN inspected_schemas ns
  ON ns.oid = tbl.relnamespace
WHERE con.conname ILIKE ANY
        (ARRAY['%deletion%', '%tombstone%', '%retention%'])
   OR pg_get_constraintdef(con.oid, true) ILIKE ANY
        (ARRAY['%deletion%', '%tombstone%', '%retention%'])
ORDER BY schema_name, table_name, constraint_name;

-- NOT APPROVED FOR EXECUTION.
-- Catalog cross-check for objects that may be hidden from information_schema.
SELECT n.nspname AS schema_name,
       c.relname AS table_name,
       c.relkind,
       a.attname AS column_name,
       format_type(a.atttypid, a.atttypmod) AS data_type
FROM pg_class c
JOIN pg_namespace n
  ON n.oid = c.relnamespace
LEFT JOIN pg_attribute a
  ON a.attrelid = c.oid
 AND a.attnum > 0
 AND NOT a.attisdropped
WHERE n.nspname <> 'information_schema'
  AND n.nspname NOT LIKE 'pg_%'
  AND (
    c.relname ILIKE ANY
      (ARRAY['%deletion%', '%tombstone%', '%retention%'])
    OR a.attname ILIKE ANY
      (ARRAY['%deletion%', '%tombstone%', '%retention%'])
  )
ORDER BY schema_name, table_name, a.attnum;

-- Interpretation:
-- Unexpected deletion objects, routines, active destructive triggers,
-- competing indexes, or unreviewed constraints block progression. Empty
-- information_schema results do not prove absence because visibility depends
-- on the inspection role.

-- ============================================================================
-- M0.4 — Roles, memberships, privileges, ACLs, default privileges and RLS
-- ============================================================================

-- NOT APPROVED FOR EXECUTION.
WITH expected(role_name) AS (
  VALUES
    ('anon'::name),
    ('authenticated'::name),
    ('service_role'::name)
)
SELECT e.role_name,
       r.oid IS NOT NULL AS role_present,
       r.rolcanlogin,
       r.rolsuper,
       r.rolinherit,
       r.rolcreaterole
FROM expected e
LEFT JOIN pg_roles r
  ON r.rolname = e.role_name
ORDER BY e.role_name;

-- NOT APPROVED FOR EXECUTION.
-- PostgreSQL 17 recursive membership paths with per-edge options.
WITH RECURSIVE role_paths AS (
  SELECT r.oid AS start_oid,
         r.oid AS current_oid,
         ARRAY[r.oid] AS role_oids,
         ARRAY[r.rolname::text] AS role_path,
         ARRAY[r.rolinherit] AS role_inherit_flags,
         ARRAY[]::boolean[] AS admin_options,
         ARRAY[]::boolean[] AS inherit_options,
         ARRAY[]::boolean[] AS set_options
  FROM pg_roles r

  UNION ALL

  SELECT rp.start_oid,
         granted.oid,
         rp.role_oids || granted.oid,
         rp.role_path || granted.rolname::text,
         rp.role_inherit_flags || granted.rolinherit,
         rp.admin_options || m.admin_option,
         rp.inherit_options || m.inherit_option,
         rp.set_options || m.set_option
  FROM role_paths rp
  JOIN pg_auth_members m
    ON m.member = rp.current_oid
  JOIN pg_roles granted
    ON granted.oid = m.roleid
  WHERE NOT granted.oid = ANY (rp.role_oids)
)
SELECT start.rolname AS member_role,
       target.rolname AS reachable_role,
       rp.role_path,
       rp.role_inherit_flags,
       rp.admin_options,
       rp.inherit_options,
       rp.set_options,
       TRUE AS role_reachable,
       NOT EXISTS (
         SELECT 1
         FROM unnest(rp.inherit_options) AS x(option_value)
         WHERE NOT x.option_value
       ) AS privileges_inheritable_through_complete_path,
       NOT EXISTS (
         SELECT 1
         FROM unnest(rp.set_options) AS x(option_value)
         WHERE NOT x.option_value
       ) AS set_role_possible_through_complete_path
FROM role_paths rp
JOIN pg_roles start
  ON start.oid = rp.start_oid
JOIN pg_roles target
  ON target.oid = rp.current_oid
WHERE cardinality(rp.inherit_options) > 0
ORDER BY member_role, reachable_role, role_path;

-- NOT APPROVED FOR EXECUTION.
-- Complete direct table ACLs and ownership.
SELECT n.nspname AS schema_name,
       c.relname AS table_name,
       pg_get_userbyid(c.relowner) AS table_owner,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC'
            ELSE pg_get_userbyid(a.grantee) END AS grantee,
       a.privilege_type,
       a.is_grantable,
       CASE WHEN c.relacl IS NULL THEN 'DEFAULT_ACL'
            ELSE 'EXPLICIT_ACL' END AS acl_source
FROM pg_class c
JOIN pg_namespace n
  ON n.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(
  COALESCE(c.relacl, acldefault('r', c.relowner))
) AS a
WHERE n.nspname = 'public'
  AND c.relkind IN ('r', 'p')
  AND c.relname IN (
    'candidates', 'profiles', 'applications', 'cv_versions',
    'application_answers', 'consent_records', 'assessments',
    'assessment_overrides', 'application_status_history',
    'assignment_history', 'activity_logs', 'processing_jobs',
    'email_tasks', 'email_dispatch_intents', 'integration_sync_tasks',
    'integration_sync_attempts', 'integration_sync_reconciliations',
    'application_deletion_requests', 'application_deletion_executions',
    'application_deletion_execution_events', 'application_deletion_audit',
    'application_deletion_policy_versions',
    'application_deletion_stage_policies'
  )
ORDER BY table_name, grantee, privilege_type;

-- NOT APPROVED FOR EXECUTION.
-- Custom ALTER DEFAULT PRIVILEGES.
SELECT COALESCE(n.nspname, '<ALL_SCHEMAS>') AS schema_name,
       pg_get_userbyid(d.defaclrole) AS owning_role,
       CASE d.defaclobjtype
         WHEN 'r' THEN 'TABLE'
         WHEN 'S' THEN 'SEQUENCE'
         WHEN 'f' THEN 'FUNCTION'
         ELSE d.defaclobjtype::text
       END AS object_type,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC'
            ELSE pg_get_userbyid(a.grantee) END AS grantee,
       a.privilege_type,
       a.is_grantable
FROM pg_default_acl d
LEFT JOIN pg_namespace n
  ON n.oid = d.defaclnamespace
CROSS JOIN LATERAL aclexplode(d.defaclacl) AS a
WHERE d.defaclnamespace = 0
   OR n.nspname = 'public'
ORDER BY schema_name, owning_role, object_type, grantee, privilege_type;

-- NOT APPROVED FOR EXECUTION.
-- Direct ACL entries versus effective table privileges.
WITH principals AS (
  SELECT oid AS principal_oid,
         rolname::text AS principal_name
  FROM pg_roles
  WHERE rolname IN ('anon', 'authenticated', 'service_role')
     OR rolname NOT LIKE 'pg_%'
), target_tables AS (
  SELECT c.oid,
         n.nspname,
         c.relname,
         c.relacl,
         c.relowner
  FROM pg_class c
  JOIN pg_namespace n
    ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relkind IN ('r', 'p')
    AND c.relname IN (
      'candidates', 'profiles', 'applications', 'cv_versions',
      'application_answers', 'consent_records', 'assessments',
      'assessment_overrides', 'application_status_history',
      'assignment_history', 'activity_logs', 'processing_jobs',
      'email_tasks', 'email_dispatch_intents', 'integration_sync_tasks',
      'integration_sync_attempts', 'integration_sync_reconciliations',
      'application_deletion_requests', 'application_deletion_executions',
      'application_deletion_execution_events', 'application_deletion_audit',
      'application_deletion_policy_versions',
      'application_deletion_stage_policies'
    )
), privileges(privilege_type) AS (
  VALUES ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE')
)
SELECT p.principal_name,
       t.nspname AS schema_name,
       t.relname AS table_name,
       v.privilege_type,
       EXISTS (
         SELECT 1
         FROM aclexplode(
           COALESCE(t.relacl, acldefault('r', t.relowner))
         ) AS direct_acl
         WHERE direct_acl.grantee = p.principal_oid
           AND direct_acl.privilege_type = v.privilege_type
       ) AS direct_acl_granted,
       has_table_privilege(
         p.principal_name,
         t.oid,
         v.privilege_type
       ) AS effective_privilege,
       CASE WHEN t.relacl IS NULL THEN 'DEFAULT_ACL'
            ELSE 'EXPLICIT_ACL' END AS direct_acl_source
FROM principals p
CROSS JOIN target_tables t
CROSS JOIN privileges v
ORDER BY p.principal_name, t.relname, v.privilege_type;

-- NOT APPROVED FOR EXECUTION.
-- Direct ACL entries versus effective sequence privileges.
WITH principals AS (
  SELECT oid AS principal_oid,
         rolname::text AS principal_name
  FROM pg_roles
  WHERE rolname IN ('anon', 'authenticated', 'service_role')
     OR rolname NOT LIKE 'pg_%'
), target_sequences AS (
  SELECT c.oid,
         n.nspname,
         c.relname,
         c.relacl,
         c.relowner
  FROM pg_class c
  JOIN pg_namespace n
    ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relkind = 'S'
), privileges(privilege_type) AS (
  VALUES ('USAGE'), ('SELECT'), ('UPDATE')
)
SELECT p.principal_name,
       s.nspname AS schema_name,
       s.relname AS sequence_name,
       v.privilege_type,
       EXISTS (
         SELECT 1
         FROM aclexplode(
           COALESCE(s.relacl, acldefault('S', s.relowner))
         ) AS direct_acl
         WHERE direct_acl.grantee = p.principal_oid
           AND direct_acl.privilege_type = v.privilege_type
       ) AS direct_acl_granted,
       has_sequence_privilege(
         p.principal_name,
         s.oid,
         v.privilege_type
       ) AS effective_privilege,
       CASE WHEN s.relacl IS NULL THEN 'DEFAULT_ACL'
            ELSE 'EXPLICIT_ACL' END AS direct_acl_source
FROM principals p
CROSS JOIN target_sequences s
CROSS JOIN privileges v
ORDER BY p.principal_name, s.relname, v.privilege_type;

-- NOT APPROVED FOR EXECUTION.
-- Effective EXECUTE privileges for the complete RPC inventory. This query
-- checks actual database roles only; PUBLIC ACL entries remain visible through
-- the direct ACL result, and has_function_privilege accounts for PUBLIC and
-- inherited role privileges when evaluating each actual role.
WITH relevant_rpc_names(routine_name) AS (
  VALUES
    ('create_application'), ('list_dashboard_applications'),
    ('read_dashboard_application'), ('read_dashboard_metrics'),
    ('list_dashboard_jobs'), ('read_dashboard_job'),
    ('list_active_recruiters'), ('read_profile_for_auth_user'),
    ('change_application_status'), ('assign_application'),
    ('create_assessment'), ('persist_assessment_result'),
    ('transition_assessment'), ('create_assessment_override'),
    ('enqueue_processing_job'), ('claim_processing_jobs'),
    ('renew_processing_job_lease'), ('complete_processing_job'),
    ('retry_processing_job'), ('fail_processing_job'),
    ('recover_expired_processing_jobs'), ('create_email_task'),
    ('approve_email_task'), ('cancel_email_task'), ('claim_email_tasks'),
    ('renew_email_task_lease'), ('create_email_dispatch_intent'),
    ('record_email_dispatch_outcome'), ('retry_email_task'),
    ('recover_expired_email_dispatch_intents'),
    ('reconcile_email_dispatch_intent'), ('request_integration_sync'),
    ('approve_integration_sync'), ('reject_integration_sync'),
    ('claim_integration_sync_tasks'), ('renew_integration_sync_lease'),
    ('prepare_integration_sync_attempt'),
    ('start_integration_sync_attempt'),
    ('complete_integration_sync_attempt'), ('reconcile_integration_sync'),
    ('recover_expired_integration_sync_task'),
    ('run_expired_integration_sync_recovery'),
    ('read_integration_sync_approval_source'),
    ('request_application_deletion'), ('decide_application_deletion'),
    ('approve_application_deletion'), ('reject_application_deletion'),
    ('cancel_application_deletion'), ('abandon_approved_deletion'),
    ('list_application_deletion_history'), ('claim_application_deletion'),
    ('renew_application_deletion_lease'),
    ('record_application_deletion_event'),
    ('finalise_application_deletion')
), principals AS (
  SELECT oid AS principal_oid,
         rolname::text AS principal_name
  FROM pg_roles
  WHERE rolname IN ('anon', 'authenticated', 'service_role')
     OR rolname NOT LIKE 'pg_%'
)
SELECT p.principal_name AS principal,
       n.nspname AS schema_name,
       f.proname AS routine_name,
       pg_get_function_identity_arguments(f.oid) AS exact_signature,
       pg_get_userbyid(f.proowner) AS owner,
       f.prosecdef AS security_definer,
       EXISTS (
         SELECT 1
         FROM aclexplode(
           COALESCE(f.proacl, acldefault('f', f.proowner))
         ) AS direct_acl
         WHERE direct_acl.grantee = p.principal_oid
           AND direct_acl.privilege_type = 'EXECUTE'
       ) AS direct_acl_execute,
       has_function_privilege(
         p.principal_name,
         f.oid,
         'EXECUTE'
       ) AS effective_execute,
       CASE WHEN f.proacl IS NULL THEN 'DEFAULT_ACL'
            ELSE 'EXPLICIT_ACL' END AS direct_acl_source
FROM principals p
CROSS JOIN relevant_rpc_names r
JOIN pg_proc f
  ON f.proname = r.routine_name
JOIN pg_namespace n
  ON n.oid = f.pronamespace
WHERE n.nspname = 'public'
ORDER BY p.principal_name, routine_name, exact_signature;

-- NOT APPROVED FOR EXECUTION.
-- RLS enabled/forced state.
SELECT n.nspname AS schema_name,
       c.relname AS table_name,
       c.relrowsecurity AS rls_enabled,
       c.relforcerowsecurity AS rls_forced
FROM pg_class c
JOIN pg_namespace n
  ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN (
    'applications', 'cv_versions', 'application_answers',
    'consent_records', 'assessments', 'assessment_overrides',
    'application_status_history', 'assignment_history',
    'activity_logs', 'processing_jobs', 'email_tasks',
    'email_dispatch_intents', 'integration_sync_tasks',
    'integration_sync_attempts', 'integration_sync_reconciliations',
    'application_deletion_requests', 'application_deletion_executions',
    'application_deletion_execution_events', 'application_deletion_audit',
    'application_deletion_policy_versions',
    'application_deletion_stage_policies'
  );

-- NOT APPROVED FOR EXECUTION.
-- RLS policies.
SELECT schemaname,
       tablename,
       policyname,
       permissive,
       roles,
       cmd,
       qual,
       with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN (
    'applications', 'cv_versions', 'application_answers',
    'consent_records', 'assessments', 'assessment_overrides',
    'application_status_history', 'assignment_history',
    'activity_logs', 'processing_jobs', 'email_tasks',
    'email_dispatch_intents', 'integration_sync_tasks',
    'integration_sync_attempts', 'integration_sync_reconciliations',
    'application_deletion_requests', 'application_deletion_executions',
    'application_deletion_execution_events', 'application_deletion_audit',
    'application_deletion_policy_versions',
    'application_deletion_stage_policies'
  );

-- Interpretation:
-- Direct ACL results do not establish effective access. Effective checks must
-- be evaluated with ownership, PUBLIC, and inherited role membership in view.
-- Unsafe effective grants, unexpected ownership, unreviewed default
-- privileges, permissive RLS policies, missing RLS, or missing executor-role
-- controls block progression.

-- ============================================================================
-- M0.5 — Operational activity and state definitions
-- ============================================================================

-- NOT APPROVED FOR EXECUTION.
SELECT status,
       count(*)
FROM public.processing_jobs
GROUP BY status
ORDER BY status;

-- NOT APPROVED FOR EXECUTION.
SELECT status,
       count(*)
FROM public.email_tasks
GROUP BY status
ORDER BY status;

-- NOT APPROVED FOR EXECUTION.
SELECT status,
       count(*)
FROM public.email_dispatch_intents
GROUP BY status
ORDER BY status;

-- NOT APPROVED FOR EXECUTION.
SELECT request_state,
       operational_status,
       active_sync,
       reconciliation_required,
       current_attempt_outcome,
       count(*)
FROM public.integration_sync_tasks
GROUP BY request_state,
         operational_status,
         active_sync,
         reconciliation_required,
         current_attempt_outcome
ORDER BY request_state,
         operational_status,
         current_attempt_outcome;

-- NOT APPROVED FOR EXECUTION.
SELECT attempt_phase,
       provider_outcome,
       count(*)
FROM public.integration_sync_attempts
GROUP BY attempt_phase, provider_outcome
ORDER BY attempt_phase, provider_outcome;

-- NOT APPROVED FOR EXECUTION.
SELECT outcome,
       evidence_type,
       count(*)
FROM public.integration_sync_reconciliations
GROUP BY outcome, evidence_type
ORDER BY outcome, evidence_type;

-- NOT APPROVED FOR EXECUTION.
-- Processing jobs with active, unexpired leases.
SELECT count(*) AS active_unexpired_processing_leases
FROM public.processing_jobs
WHERE status = 'processing'
  AND lease_expires_at IS NOT NULL
  AND lease_expires_at > pg_catalog.clock_timestamp();

-- NOT APPROVED FOR EXECUTION.
-- Email tasks with active, unexpired leases.
SELECT count(*) AS active_unexpired_email_leases
FROM public.email_tasks
WHERE status = 'processing'
  AND lease_expires_at IS NOT NULL
  AND lease_expires_at > pg_catalog.clock_timestamp();

-- NOT APPROVED FOR EXECUTION.
-- Email dispatch intents with uncertain provider outcomes.
SELECT count(*) AS uncertain_email_dispatch_intents
FROM public.email_dispatch_intents
WHERE status = 'uncertain';

-- NOT APPROVED FOR EXECUTION.
-- Integration sync tasks with active, unexpired leases.
SELECT count(*) AS active_unexpired_integration_leases
FROM public.integration_sync_tasks
WHERE operational_status = 'processing'
  AND lease_expires_at IS NOT NULL
  AND lease_expires_at > pg_catalog.clock_timestamp();

-- NOT APPROVED FOR EXECUTION.
-- Integration attempts with uncertain provider outcomes.
SELECT count(*) AS uncertain_integration_attempts
FROM public.integration_sync_attempts
WHERE provider_outcome = 'uncertain';

-- NOT APPROVED FOR EXECUTION.
-- Integration reconciliations with unresolved outcomes.
SELECT count(*) AS unresolved_integration_reconciliations
FROM public.integration_sync_reconciliations
WHERE outcome = 'unresolved';

-- NOT APPROVED FOR EXECUTION.
-- Operational CHECK constraints.
SELECT n.nspname AS schema_name,
       c.relname AS table_name,
       con.conname AS constraint_name,
       pg_get_constraintdef(con.oid, true) AS constraint_definition
FROM pg_constraint con
JOIN pg_class c
  ON c.oid = con.conrelid
JOIN pg_namespace n
  ON n.oid = c.relnamespace
WHERE con.contype = 'c'
  AND n.nspname = 'public'
  AND c.relname IN (
    'processing_jobs', 'email_tasks', 'email_dispatch_intents',
    'integration_sync_tasks', 'integration_sync_attempts',
    'integration_sync_reconciliations'
  )
ORDER BY table_name, constraint_name;

-- NOT APPROVED FOR EXECUTION.
-- Enum-backed operational state and outcome columns.
WITH relevant_columns(table_name, column_name) AS (
  VALUES
    ('processing_jobs', 'status'),
    ('email_tasks', 'status'),
    ('email_dispatch_intents', 'status'),
    ('integration_sync_tasks', 'request_state'),
    ('integration_sync_tasks', 'operational_status'),
    ('integration_sync_tasks', 'active_sync'),
    ('integration_sync_tasks', 'reconciliation_required'),
    ('integration_sync_tasks', 'current_provider_attempt_phase'),
    ('integration_sync_tasks', 'current_attempt_outcome'),
    ('integration_sync_tasks', 'last_reconciliation_outcome'),
    ('integration_sync_attempts', 'attempt_phase'),
    ('integration_sync_attempts', 'provider_outcome'),
    ('integration_sync_reconciliations', 'outcome'),
    ('integration_sync_reconciliations', 'evidence_type'),
    ('integration_sync_reconciliations', 'previous_status'),
    ('integration_sync_reconciliations', 'resulting_status')
)
SELECT n.nspname AS schema_name,
       c.relname AS table_name,
       a.attname AS column_name,
       format_type(a.atttypid, a.atttypmod) AS data_type,
       ty.typname AS enum_type,
       e.enumsortorder,
       e.enumlabel AS allowed_value
FROM relevant_columns rc
JOIN pg_namespace n
  ON n.nspname = 'public'
LEFT JOIN pg_class c
  ON c.relnamespace = n.oid
 AND c.relname = rc.table_name
LEFT JOIN pg_attribute a
  ON a.attrelid = c.oid
 AND a.attname = rc.column_name
 AND a.attnum > 0
 AND NOT a.attisdropped
LEFT JOIN pg_type ty
  ON ty.oid = a.atttypid
 AND ty.typtype = 'e'
LEFT JOIN pg_enum e
  ON e.enumtypid = ty.oid
ORDER BY table_name, column_name, e.enumsortorder;

-- NOT APPROVED FOR EXECUTION.
-- Defaults for operational state and outcome columns.
WITH relevant_columns(table_name, column_name) AS (
  VALUES
    ('processing_jobs', 'status'),
    ('email_tasks', 'status'),
    ('email_dispatch_intents', 'status'),
    ('integration_sync_tasks', 'request_state'),
    ('integration_sync_tasks', 'operational_status'),
    ('integration_sync_tasks', 'active_sync'),
    ('integration_sync_tasks', 'reconciliation_required'),
    ('integration_sync_tasks', 'current_provider_attempt_phase'),
    ('integration_sync_tasks', 'current_attempt_outcome'),
    ('integration_sync_tasks', 'last_reconciliation_outcome'),
    ('integration_sync_attempts', 'attempt_phase'),
    ('integration_sync_attempts', 'provider_outcome'),
    ('integration_sync_reconciliations', 'outcome'),
    ('integration_sync_reconciliations', 'evidence_type'),
    ('integration_sync_reconciliations', 'previous_status'),
    ('integration_sync_reconciliations', 'resulting_status')
)
SELECT n.nspname AS schema_name,
       c.relname AS table_name,
       a.attname AS column_name,
       format_type(a.atttypid, a.atttypmod) AS data_type,
       pg_get_expr(d.adbin, d.adrelid) AS column_default
FROM relevant_columns rc
JOIN pg_namespace n
  ON n.nspname = 'public'
LEFT JOIN pg_class c
  ON c.relnamespace = n.oid
 AND c.relname = rc.table_name
LEFT JOIN pg_attribute a
  ON a.attrelid = c.oid
 AND a.attname = rc.column_name
 AND a.attnum > 0
 AND NOT a.attisdropped
LEFT JOIN pg_attrdef d
  ON d.adrelid = a.attrelid
 AND d.adnum = a.attnum
ORDER BY table_name, column_name;

-- NOT APPROVED FOR EXECUTION.
-- Missing-object and data-type blocker report.
WITH expected(table_name, column_name, expected_type) AS (
  VALUES
    ('processing_jobs', 'status', 'text'),
    ('email_tasks', 'status', 'text'),
    ('email_dispatch_intents', 'status', 'text'),
    ('integration_sync_tasks', 'request_state', 'text'),
    ('integration_sync_tasks', 'operational_status', 'text'),
    ('integration_sync_tasks', 'active_sync', 'boolean'),
    ('integration_sync_tasks', 'reconciliation_required', 'boolean'),
    ('integration_sync_tasks', 'current_provider_attempt_phase', 'text'),
    ('integration_sync_tasks', 'current_attempt_outcome', 'text'),
    ('integration_sync_tasks', 'last_reconciliation_outcome', 'text'),
    ('integration_sync_attempts', 'attempt_phase', 'text'),
    ('integration_sync_attempts', 'provider_outcome', 'text'),
    ('integration_sync_reconciliations', 'outcome', 'text'),
    ('integration_sync_reconciliations', 'evidence_type', 'text'),
    ('integration_sync_reconciliations', 'previous_status', 'text'),
    ('integration_sync_reconciliations', 'resulting_status', 'text')
)
SELECT e.table_name,
       e.column_name,
       e.expected_type,
       CASE
         WHEN c.oid IS NULL THEN 'MISSING_TABLE'
         WHEN a.attnum IS NULL THEN 'MISSING_COLUMN'
         WHEN e.expected_type = 'text'
              AND ty.typcategory = 'S'
           THEN 'OK'
         WHEN format_type(a.atttypid, a.atttypmod) <> e.expected_type
           THEN 'UNEXPECTED_DATA_TYPE'
         ELSE 'OK'
       END AS inspection_result,
       CASE
         WHEN a.attnum IS NULL THEN NULL
         ELSE format_type(a.atttypid, a.atttypmod)
       END AS actual_data_type,
       CASE
         WHEN a.attnum IS NULL THEN NULL
         ELSE pg_get_expr(d.adbin, d.adrelid)
       END AS column_default
FROM expected e
JOIN pg_namespace n
  ON n.nspname = 'public'
LEFT JOIN pg_class c
  ON c.relnamespace = n.oid
 AND c.relname = e.table_name
LEFT JOIN pg_attribute a
  ON a.attrelid = c.oid
 AND a.attname = e.column_name
 AND a.attnum > 0
 AND NOT a.attisdropped
LEFT JOIN pg_type ty
  ON ty.oid = a.atttypid
LEFT JOIN pg_attrdef d
  ON d.adrelid = a.attrelid
 AND d.adnum = a.attnum
ORDER BY e.table_name, e.column_name;

-- Interpretation:
-- Active unexpired leases, uncertain provider outcomes, or unresolved
-- reconciliations block deletion execution until safely stopped, confirmed, or
-- reconciled. Missing columns, unexpected types, missing state definitions,
-- or values not justified by CHECK constraints or enum definitions also block
-- interpretation. Repository migration 0009 confirms the integration state
-- columns and text-backed checks; production catalog results are authoritative.

-- ============================================================================
-- M0.6 — Relevant RPC signatures, security properties and application routes
-- ============================================================================

-- NOT APPROVED FOR EXECUTION.
-- Complete expected RPC inventory, matching overloads and exact signatures.
WITH relevant_rpc_names(routine_name) AS (
  VALUES
    ('create_application'),
    ('list_dashboard_applications'),
    ('read_dashboard_application'),
    ('read_dashboard_metrics'),
    ('list_dashboard_jobs'),
    ('read_dashboard_job'),
    ('list_active_recruiters'),
    ('read_profile_for_auth_user'),
    ('change_application_status'),
    ('assign_application'),
    ('create_assessment'),
    ('persist_assessment_result'),
    ('transition_assessment'),
    ('create_assessment_override'),
    ('enqueue_processing_job'),
    ('claim_processing_jobs'),
    ('renew_processing_job_lease'),
    ('complete_processing_job'),
    ('retry_processing_job'),
    ('fail_processing_job'),
    ('recover_expired_processing_jobs'),
    ('create_email_task'),
    ('approve_email_task'),
    ('cancel_email_task'),
    ('claim_email_tasks'),
    ('renew_email_task_lease'),
    ('create_email_dispatch_intent'),
    ('record_email_dispatch_outcome'),
    ('retry_email_task'),
    ('recover_expired_email_dispatch_intents'),
    ('reconcile_email_dispatch_intent'),
    ('request_integration_sync'),
    ('approve_integration_sync'),
    ('reject_integration_sync'),
    ('claim_integration_sync_tasks'),
    ('renew_integration_sync_lease'),
    ('prepare_integration_sync_attempt'),
    ('start_integration_sync_attempt'),
    ('complete_integration_sync_attempt'),
    ('reconcile_integration_sync'),
    ('recover_expired_integration_sync_task'),
    ('run_expired_integration_sync_recovery'),
    ('read_integration_sync_approval_source'),
    ('request_application_deletion'),
    ('decide_application_deletion'),
    ('approve_application_deletion'),
    ('reject_application_deletion'),
    ('cancel_application_deletion'),
    ('abandon_approved_deletion'),
    ('list_application_deletion_history'),
    ('claim_application_deletion'),
    ('renew_application_deletion_lease'),
    ('record_application_deletion_event'),
    ('finalise_application_deletion')
)
SELECT r.routine_name AS expected_routine_name,
       n.nspname AS schema_name,
       p.proname AS routine_name,
       CASE p.prokind
         WHEN 'f' THEN 'FUNCTION'
         WHEN 'p' THEN 'PROCEDURE'
         WHEN 'a' THEN 'AGGREGATE'
         WHEN 'w' THEN 'WINDOW'
         ELSE p.prokind::text
       END AS routine_kind,
       pg_get_function_identity_arguments(p.oid) AS exact_signature,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       p.proconfig AS configuration,
       CASE
         WHEN p.prokind IN ('f', 'w', 'p')
           THEN pg_get_functiondef(p.oid)
         ELSE NULL
       END AS definition
FROM relevant_rpc_names r
LEFT JOIN pg_proc p
  ON p.proname = r.routine_name
 AND p.pronamespace = (
   SELECT oid
   FROM pg_namespace
   WHERE nspname = 'public'
 )
LEFT JOIN pg_namespace n
  ON n.oid = p.pronamespace
ORDER BY r.routine_name, exact_signature;

-- NOT APPROVED FOR EXECUTION.
-- Direct EXECUTE ACLs and effective EXECUTE privileges for the complete RPC
-- inventory. Effective checks include PUBLIC and inherited role privileges.
WITH relevant_rpc_names(routine_name) AS (
  VALUES
    ('create_application'), ('list_dashboard_applications'),
    ('read_dashboard_application'), ('read_dashboard_metrics'),
    ('list_dashboard_jobs'), ('read_dashboard_job'),
    ('list_active_recruiters'), ('read_profile_for_auth_user'),
    ('change_application_status'), ('assign_application'),
    ('create_assessment'), ('persist_assessment_result'),
    ('transition_assessment'), ('create_assessment_override'),
    ('enqueue_processing_job'), ('claim_processing_jobs'),
    ('renew_processing_job_lease'), ('complete_processing_job'),
    ('retry_processing_job'), ('fail_processing_job'),
    ('recover_expired_processing_jobs'), ('create_email_task'),
    ('approve_email_task'), ('cancel_email_task'), ('claim_email_tasks'),
    ('renew_email_task_lease'), ('create_email_dispatch_intent'),
    ('record_email_dispatch_outcome'), ('retry_email_task'),
    ('recover_expired_email_dispatch_intents'),
    ('reconcile_email_dispatch_intent'), ('request_integration_sync'),
    ('approve_integration_sync'), ('reject_integration_sync'),
    ('claim_integration_sync_tasks'), ('renew_integration_sync_lease'),
    ('prepare_integration_sync_attempt'),
    ('start_integration_sync_attempt'),
    ('complete_integration_sync_attempt'), ('reconcile_integration_sync'),
    ('recover_expired_integration_sync_task'),
    ('run_expired_integration_sync_recovery'),
    ('read_integration_sync_approval_source'),
    ('request_application_deletion'), ('decide_application_deletion'),
    ('approve_application_deletion'), ('reject_application_deletion'),
    ('cancel_application_deletion'), ('abandon_approved_deletion'),
    ('list_application_deletion_history'), ('claim_application_deletion'),
    ('renew_application_deletion_lease'),
    ('record_application_deletion_event'),
    ('finalise_application_deletion')
), principals AS (
  SELECT oid AS principal_oid,
         rolname::text AS principal_name
  FROM pg_roles
  WHERE rolname IN ('anon', 'authenticated', 'service_role')
     OR rolname NOT LIKE 'pg_%'
)
SELECT p.principal_name,
       n.nspname AS schema_name,
       f.proname AS routine_name,
       pg_get_function_identity_arguments(f.oid) AS exact_signature,
       pg_get_userbyid(f.proowner) AS owner,
       f.prosecdef AS security_definer,
       EXISTS (
         SELECT 1
         FROM aclexplode(
           COALESCE(f.proacl, acldefault('f', f.proowner))
         ) AS direct_acl
         WHERE direct_acl.grantee = p.principal_oid
           AND direct_acl.privilege_type = 'EXECUTE'
       ) AS direct_acl_execute,
       has_function_privilege(
         p.principal_name,
         f.oid,
         'EXECUTE'
       ) AS effective_execute,
       CASE WHEN f.proacl IS NULL THEN 'DEFAULT_ACL'
            ELSE 'EXPLICIT_ACL' END AS direct_acl_source
FROM principals p
CROSS JOIN relevant_rpc_names r
JOIN pg_proc f
  ON f.proname = r.routine_name
JOIN pg_namespace n
  ON n.oid = f.pronamespace
WHERE n.nspname = 'public'
ORDER BY p.principal_name, routine_name, exact_signature;

-- Repository-confirmed route inventory for manual review:
--   /dashboard
--   /dashboard/applications
--   /dashboard/applications/[applicationId]
--   /dashboard/jobs
--   /dashboard/jobs/[jobId]
-- The application server actions also revalidate /dashboard/admin/deletions,
-- but no corresponding route was confirmed in the inspected route inventory.
-- Direct application routes must not expose non-visible lifecycle states.

-- Interpretation:
-- Missing routines, unexpected overloads, unsafe ownership or search_path
-- configuration, unintended EXECUTE grants, or effective execution through
-- PUBLIC/inherited roles block progression. The exact production catalog
-- output is authoritative; repository inventory is an inspection expectation,
-- not a production-state assertion.

-- ============================================================================
-- End of M0 production preflight. Final review only; not execution approval.
-- ============================================================================
