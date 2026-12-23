# XK Recruiter Dashboard — Phase 1.4 Migration Design Specification

## 1. Purpose and scope

This is a design-only specification for the future application-only deletion migrations. It translates the approved Phase 1–1.3 documents into M0–M6 preflight, DDL, constraints, RPC, grant, event-validation, deployment, and testing requirements.

No SQL was executed, no database was accessed, no migration file was created or modified, and no application workflow was implemented. SQL fragments below are illustrative and **NOT APPROVED FOR EXECUTION**.

## 2. Repository and deployment baseline

Initial status:

```text
 M src/server/applications/actions.ts
?? docs/application-deletion-phase-1-retention-matrix.md
?? docs/application-deletion-phase-1.1-architecture-decisions.md
?? docs/application-deletion-phase-1.2-database-architecture.md
?? docs/application-deletion-phase-1.3-implementation-readiness.md
?? docs/application-deletion-technical-design-review.md
?? supabase/migrations/0018_application_deletion_workflow.sql
```

Migrations are numbered `0001`–`0018`; `0018` is untracked and unapproved. Local Git state does not prove whether any environment applied it.

Evidence labels: **VERIFIED** = repository evidence; **INFERRED** = conclusion from verified evidence; **UNVERIFIED** = production/provider/deployment/legal evidence required; **RECOMMENDATION** = proposed treatment; **UNRESOLVED** = not closable from this repository.

Migration numbering is conditional: use a reviewed `0018` only if every environment proves no `0018` or equivalent deletion objects were applied. Otherwise preserve the draft and continue at the next safe number after documenting deployed objects. Never create competing migrations with the same number.

## 3. M0 — deployment and data preflight

M0 is read-only and must be run by an authorised operator against the target environment. The migration-history table name must be confirmed before running the first query.

### M0.1 Migration history

```sql
-- NOT APPROVED FOR EXECUTION; confirm table name/version first.
SELECT version, name
FROM supabase_migrations.schema_migrations
ORDER BY version;
```

Checks whether `0018` or an equivalent deletion migration is recorded. A safe result is a known protected baseline with no deletion objects, or a fully documented applied deletion migration. Missing access, an unexplained `0018`, or partial deletion objects blocks migration-number selection.

### M0.2 Application columns, constraints, and duplicates

```sql
-- NOT APPROVED FOR EXECUTION.
SELECT column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'applications'
ORDER BY ordinal_position;

SELECT constraint_name, constraint_type
FROM information_schema.table_constraints
WHERE table_schema = 'public' AND table_name = 'applications'
ORDER BY constraint_name;

SELECT candidate_id, job_id, count(*) AS application_count,
       array_agg(id ORDER BY created_at, id) AS application_ids
FROM public.applications
GROUP BY candidate_id, job_id
HAVING count(*) > 1;
```

The duplicate query must return zero rows before replacing `applications_candidate_job_key`. Existing lifecycle columns, deletion constraints, or duplicates block the proposed clean migration and require data classification.

### M0.3 Existing deletion objects

```sql
-- NOT APPROVED FOR EXECUTION.
SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_schema IN ('public', 'supabase_migrations')
  AND (table_name ILIKE '%deletion%' OR table_name ILIKE '%tombstone%');

SELECT routine_schema, routine_name, routine_type
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND (routine_name ILIKE '%deletion%' OR routine_name ILIKE '%tombstone%');

SELECT trigger_schema, event_object_table, trigger_name, event_manipulation
FROM information_schema.triggers
WHERE trigger_schema = 'public'
  AND (event_object_table ILIKE '%application%' OR trigger_name ILIKE '%deletion%');
```

Safe result: no unreviewed deletion objects, or a complete approved inventory. Partial/unexpected objects block migration design assumptions.

### M0.4 Operational work and privileges

```sql
-- NOT APPROVED FOR EXECUTION.
SELECT status, count(*) FROM public.processing_jobs GROUP BY status ORDER BY status;
SELECT status, count(*) FROM public.email_tasks GROUP BY status ORDER BY status;
SELECT status, count(*) FROM public.email_dispatch_intents GROUP BY status ORDER BY status;
SELECT request_state, operational_status, active_sync,
       reconciliation_required, current_attempt_outcome, count(*)
FROM public.integration_sync_tasks
GROUP BY request_state, operational_status, active_sync,
         reconciliation_required, current_attempt_outcome;
```

Active leases, uncertain provider outcomes, or unknown worker behavior block destructive execution. The following read-only catalog review is also required:

```sql
-- NOT APPROVED FOR EXECUTION.
SELECT n.nspname, p.proname,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       pg_get_functiondef(p.oid) AS definition
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('create_application','list_dashboard_applications',
    'read_dashboard_application','read_dashboard_metrics',
    'change_application_status','assign_application','create_assessment',
    'persist_assessment_result','create_assessment_override',
    'enqueue_processing_job','claim_processing_jobs','complete_processing_job',
    'retry_processing_job','fail_processing_job','recover_expired_processing_jobs',
    'create_email_task','approve_email_task','cancel_email_task',
    'claim_email_tasks','renew_email_task_lease','create_email_dispatch_intent',
    'record_email_dispatch_outcome','retry_email_task',
    'reconcile_email_dispatch_intent','request_integration_sync',
    'approve_integration_sync','reject_integration_sync',
    'claim_integration_sync_tasks','complete_integration_sync_attempt',
    'reconcile_integration_sync','run_expired_integration_sync_recovery',
    'request_application_deletion','approve_application_deletion',
    'reject_application_deletion','cancel_application_deletion',
    'abandon_approved_deletion','claim_application_deletion',
    'record_application_deletion_event','finalise_application_deletion');
```

The catalog result must confirm reviewed owners, `SECURITY DEFINER` use, safe `search_path`, and no unintended `PUBLIC`/`anon`/`authenticated` execution grants.

The M0 privilege inspection must also include the following read-only checks:

```sql
-- NOT APPROVED FOR EXECUTION: complete table ACLs and ownership.
-- relacl NULL is expanded from the owner-specific default ACL.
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
JOIN pg_namespace n ON n.oid = c.relnamespace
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

-- NOT APPROVED FOR EXECUTION: custom ALTER DEFAULT PRIVILEGES.
-- This finds defaults that could grant access to future tables, sequences,
-- or functions in relevant schemas.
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
LEFT JOIN pg_namespace n ON n.oid = d.defaclnamespace
CROSS JOIN LATERAL aclexplode(d.defaclacl) AS a
WHERE d.defaclnamespace = 0
   OR n.nspname IN ('public')
ORDER BY schema_name, owning_role, object_type, grantee, privilege_type;

-- NOT APPROVED FOR EXECUTION: expected roles. PUBLIC is OID 0 and is not
-- represented in pg_roles; all other missing roles are production findings.
WITH expected(role_name) AS (
  VALUES ('anon'::name), ('authenticated'::name), ('service_role'::name)
)
SELECT e.role_name, (r.oid IS NOT NULL) AS role_present
FROM expected e
LEFT JOIN pg_roles r ON r.rolname = e.role_name
ORDER BY e.role_name;

-- NOT APPROVED FOR EXECUTION: role membership and inheritance paths.
SELECT member.rolname AS member_role,
       member.rolinherit AS member_inherits,
       granted.rolname AS granted_role,
       m.admin_option
FROM pg_auth_members m
JOIN pg_roles member ON member.oid = m.member
JOIN pg_roles granted ON granted.oid = m.roleid
ORDER BY member_role, granted_role;

-- NOT APPROVED FOR EXECUTION: effective privileges after role membership.
-- PUBLIC is assessed separately through OID 0 ACL entries because it is not
-- a pg_roles row. Non-PUBLIC results include inherited privileges.
WITH principals AS (
  SELECT oid, rolname
  FROM pg_roles
  WHERE rolname IN ('anon', 'authenticated', 'service_role')
     OR rolname NOT LIKE 'pg_%'
), target_tables AS (
  SELECT c.oid, n.nspname, c.relname
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relname IN ('candidates', 'profiles', 'applications',
      'cv_versions', 'application_answers', 'consent_records',
      'assessments', 'assessment_overrides', 'processing_jobs',
      'email_tasks', 'email_dispatch_intents', 'integration_sync_tasks',
      'integration_sync_attempts', 'integration_sync_reconciliations',
      'application_deletion_requests', 'application_deletion_executions',
      'application_deletion_execution_events', 'application_deletion_audit',
      'application_deletion_policy_versions',
      'application_deletion_stage_policies')
)
SELECT p.rolname AS principal,
       t.nspname AS schema_name,
       t.relname AS table_name,
       privilege.privilege_type,
       has_table_privilege(p.rolname, t.oid, privilege.privilege_type)
         AS effective_privilege
FROM principals p CROSS JOIN target_tables t
CROSS JOIN (VALUES ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'))
  AS privilege(privilege_type)
ORDER BY principal, table_name, privilege_type;

-- NOT APPROVED FOR EXECUTION: inspect all relevant sequence privileges.
-- The target catalog and sequence ownership must be verified first.
SELECT n.nspname AS schema_name, c.relname AS sequence_name,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC'
            ELSE pg_get_userbyid(a.grantee) END AS grantee,
       a.privilege_type, a.is_grantable
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(
  COALESCE(c.relacl, acldefault('S', c.relowner))
) AS a
WHERE n.nspname = 'public'
  AND c.relkind = 'S'
  AND a.privilege_type IN ('USAGE', 'SELECT', 'UPDATE')
ORDER BY sequence_name, grantee, a.privilege_type;

-- NOT APPROVED FOR EXECUTION: RLS enabled/forced state.
SELECT n.nspname AS schema_name, c.relname AS table_name,
       c.relrowsecurity AS rls_enabled,
       c.relforcerowsecurity AS rls_forced
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('applications', 'cv_versions', 'application_answers',
                    'consent_records', 'assessments', 'assessment_overrides',
                    'application_status_history', 'assignment_history',
                    'activity_logs', 'processing_jobs', 'email_tasks',
                    'email_dispatch_intents', 'integration_sync_tasks',
                    'integration_sync_attempts',
                    'integration_sync_reconciliations',
                    'application_deletion_requests',
                    'application_deletion_executions',
                    'application_deletion_execution_events',
                    'application_deletion_audit',
                    'application_deletion_policy_versions',
                    'application_deletion_stage_policies');

-- NOT APPROVED FOR EXECUTION: policies.
SELECT schemaname, tablename, policyname, permissive, roles,
       cmd, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('applications', 'cv_versions', 'application_answers',
                    'consent_records', 'assessments', 'assessment_overrides',
                    'application_status_history', 'assignment_history',
                    'activity_logs', 'processing_jobs', 'email_tasks',
                    'email_dispatch_intents', 'integration_sync_tasks',
                    'integration_sync_attempts',
                    'integration_sync_reconciliations',
                    'application_deletion_requests',
                    'application_deletion_executions',
                    'application_deletion_execution_events',
                    'application_deletion_audit',
                    'application_deletion_policy_versions',
                    'application_deletion_stage_policies');

-- NOT APPROVED FOR EXECUTION: effective ACLs, ownership, and SECURITY DEFINER
-- for the existing RPC enforcement surface and proposed deletion RPCs.
-- PUBLIC is represented by ACL grantee OID 0; it is not an ordinary role
-- name and must not be passed to has_function_privilege as a role string.
SELECT n.nspname AS schema_name, p.proname,
       pg_get_function_identity_arguments(p.oid) AS exact_signature,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC'
            ELSE pg_get_userbyid(a.grantee) END AS grantee,
       a.privilege_type, a.is_grantable,
       CASE WHEN p.proacl IS NULL THEN 'DEFAULT_ACL' ELSE 'EXPLICIT_ACL' END AS acl_source
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
CROSS JOIN LATERAL aclexplode(
  COALESCE(p.proacl, acldefault('f', p.proowner))
) AS a
WHERE n.nspname = 'public'
  AND p.proname IN (
    'create_application', 'list_dashboard_applications',
    'read_dashboard_application', 'read_dashboard_metrics',
    'change_application_status', 'assign_application',
    'create_assessment', 'persist_assessment_result',
    'transition_assessment', 'create_assessment_override',
    'enqueue_processing_job', 'claim_processing_jobs',
    'renew_processing_job_lease', 'complete_processing_job',
    'retry_processing_job', 'fail_processing_job',
    'recover_expired_processing_jobs',
    'create_email_task', 'approve_email_task', 'cancel_email_task',
    'claim_email_tasks', 'renew_email_task_lease',
    'create_email_dispatch_intent', 'record_email_dispatch_outcome',
    'retry_email_task', 'recover_expired_email_dispatch_intents',
    'reconcile_email_dispatch_intent',
    'request_integration_sync', 'approve_integration_sync',
    'reject_integration_sync', 'claim_integration_sync_tasks',
    'renew_integration_sync_lease', 'prepare_integration_sync_attempt',
    'start_integration_sync_attempt', 'complete_integration_sync_attempt',
    'reconcile_integration_sync', 'recover_expired_integration_sync_task',
    'run_expired_integration_sync_recovery',
    'request_application_deletion', 'approve_application_deletion',
    'reject_application_deletion', 'cancel_application_deletion',
    'abandon_approved_deletion', 'list_application_deletion_history',
    'claim_application_deletion', 'renew_application_deletion_lease',
    'record_application_deletion_event', 'finalise_application_deletion'
  )
  AND a.privilege_type = 'EXECUTE';
```

The query intentionally returns every effective `EXECUTE` ACL entry. OID `0` is labelled `PUBLIC`; ordinary role names identify `anon`, `authenticated`, `service_role`, dedicated executor roles, and any other custom roles. Any role outside the approved grant set is flagged for review, not filtered out. The `acl_source` column distinguishes explicit from default ACL expansion.

For non-PUBLIC principals, the M0 review must also resolve effective function execution through role membership, not infer it from direct `proacl` rows alone:

```sql
-- NOT APPROVED FOR EXECUTION: effective EXECUTE after role inheritance.
WITH principals AS (
  SELECT oid, rolname
  FROM pg_roles
  WHERE rolname IN ('anon', 'authenticated', 'service_role')
     OR rolname NOT LIKE 'pg_%'
)
SELECT p.rolname AS principal,
       n.nspname AS schema_name,
       f.proname,
       pg_get_function_identity_arguments(f.oid) AS exact_signature,
       has_function_privilege(p.rolname, f.oid, 'EXECUTE')
         AS effective_execute
FROM principals p
CROSS JOIN pg_proc f
JOIN pg_namespace n ON n.oid = f.pronamespace
WHERE n.nspname = 'public'
  AND f.proname IN ('create_application', 'read_dashboard_metrics',
    'list_dashboard_applications', 'read_dashboard_application',
    'claim_application_deletion', 'finalise_application_deletion')
ORDER BY principal, proname, exact_signature;
```

The repository-backed signature inventory is: `create_application(uuid,uuid,uuid,text,uuid)`, `list_dashboard_applications(uuid,text,uuid,text,integer,integer)`, `read_dashboard_application(uuid,uuid)`, `read_dashboard_metrics(uuid)`, `change_application_status(uuid,text,uuid,text,text)`, `assign_application(uuid,uuid,uuid,text)`, `create_assessment(uuid,uuid,text,text,text,text,uuid)`, `persist_assessment_result(uuid,jsonb,numeric,text,numeric,text,numeric,text,jsonb,text[],jsonb,jsonb,jsonb,jsonb,text,jsonb,boolean)`, `transition_assessment(uuid,text,text,text)`, `create_assessment_override(uuid,text,text,uuid,uuid)` (the final `uuid` is present in migration `0016`), processing functions from `0008`, email functions from `0010`, and integration functions from `0009` with signatures obtained from `pg_get_function_identity_arguments`. The exact catalog output, including overloads and defaults, is authoritative; a name without an identified signature is **UNVERIFIED** and blocks approval. The inventory must include every proposed application-deletion function after its reviewed signature exists, not a guessed signature.

These queries require production catalog/version verification because the proposed deletion tables do not yet exist and ACL/default-ACL behavior must be confirmed in the target PostgreSQL version. A safe function grant does not establish table-level safety: `SECURITY DEFINER` can bypass ordinary table privileges, RLS may be enabled or forced independently, sequence privileges may permit unintended allocation/access, and a helper can expose unrestricted rows if its SQL is broad. The review must validate function ownership, explicit/default ACLs, effective grants to `PUBLIC`, `anon`, `authenticated`, `service_role`, and any dedicated executor role, table grants, RLS/policies, all relevant sequence privileges, and fully qualified safe functions together. For each function, the result must record whether lifecycle enforcement is inside the function or another verified database boundary; if neither is evidenced, mark it for M0 production verification.

Every listed table/function/sequence is a requested inspection target, not an assertion that the object exists. Missing objects, renamed objects, overloads absent from the repository-derived list, or unavailable runtime ACLs must be reported as production verification items and block assumptions about retention or access safety.

Table ownership, effective table grants, RLS enabled/forced state, `pg_policies`, `SECURITY DEFINER` function ownership, and function grants must be assessed together. A safe function ACL alone does not prove table safety. Do not infer that RLS is enabled because the application uses Supabase. Missing tables or roles, including any proposed dedicated executor role, are reported as missing/unverified rather than silently omitted.

`acldefault()` represents PostgreSQL's built-in default ACL expansion when an existing object's ACL is null; it does not reveal custom `ALTER DEFAULT PRIVILEGES` settings. `pg_default_acl` shows custom defaults configured by owning roles for future objects, while `relacl`/function ACLs show privileges actually present on existing objects. The custom-default inspection must identify table, sequence, and function defaults that could unintentionally grant access to future deletion objects, and those defaults must be reviewed alongside the ACLs actually present after object creation.

The relevant repository signatures that must be used as the M0 inventory seed are:

```text
list_dashboard_applications(uuid,text,uuid,text,integer,integer)
read_dashboard_application(uuid,uuid)
change_application_status(uuid,text,uuid,text,text)
assign_application(uuid,uuid,uuid,text)
create_assessment(uuid,uuid,text,text,text,text,uuid)
persist_assessment_result(uuid,jsonb,numeric,text,numeric,text,numeric,text,jsonb,text[],jsonb,jsonb,jsonb,jsonb,text,jsonb,boolean)
transition_assessment(uuid,text,text,text)
create_assessment_override(uuid,text,text,uuid,uuid)
enqueue_processing_job(text,uuid,uuid,uuid,integer,integer,timestamptz,text)
claim_processing_jobs(text,integer,integer)
renew_processing_job_lease(uuid,text,uuid,integer)
complete_processing_job(uuid,text,uuid)
retry_processing_job(uuid,text,uuid,text,text)
fail_processing_job(uuid,text,uuid,text,text,text)
recover_expired_processing_jobs(integer)
create_email_task(uuid,uuid,text,text,text,text,text,jsonb,boolean,uuid,text)
approve_email_task(uuid,uuid,text,jsonb)
cancel_email_task(uuid,uuid,text)
claim_email_tasks(text,integer,integer)
renew_email_task_lease(uuid,text,uuid,integer)
create_email_dispatch_intent(uuid,text,uuid,text)
record_email_dispatch_outcome(uuid,uuid,text,uuid,text,text,text,text)
retry_email_task(uuid,uuid,text)
recover_expired_email_dispatch_intents(integer)
reconcile_email_dispatch_intent(uuid,uuid,text,text,jsonb,text)
request_integration_sync(uuid,uuid,text,uuid,text)
approve_integration_sync(uuid,uuid,jsonb,text,text,text,text)
reject_integration_sync(uuid,uuid,text)
claim_integration_sync_tasks(text,integer,integer)
renew_integration_sync_lease(uuid,text,uuid,integer)
prepare_integration_sync_attempt(uuid,text,uuid)
start_integration_sync_attempt(uuid,text,uuid)
complete_integration_sync_attempt(uuid,text,uuid,text,text,text,text,text)
reconcile_integration_sync(uuid,uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,text,bigint,text,text,timestamptz,integer,integer)
recover_expired_integration_sync_task(uuid)
run_expired_integration_sync_recovery(integer)
```

These are migration-derived identity-argument lists, not permission assumptions. The M0 catalog result remains authoritative for overloads, owners, security-definer status, default ACL expansion, and effective grants. Proposed deletion RPC signatures must be added only after their reviewed design exists; absent or unidentifiable functions are M0 blockers.

## 4. M1 — lifecycle and active-only uniqueness

### Purpose and states

Add a non-null `applications.deletion_state` with default `active` and exactly:

```text
active, deletion_pending, deletion_approved,
deletion_in_progress, deletion_blocked, deleted
```

`active` and `deletion_pending` remain ordinarily visible and permit ordinary operations. `deletion_approved` is visible only in the authorised deletion context and blocks ordinary mutations. `deletion_in_progress`, `deletion_blocked`, and `deleted` are hidden from ordinary application views and block ordinary work. Failed execution maps the request to `failed` and the application to `deletion_blocked`; it never silently restores `active`.

Add nullable `deleted_at` and `deleted_by_request_id`; the latter FK is added later under the circular-FK sequence. A consistency check requires null deletion fields before `deleted` and non-null fields in `deleted`.

### Uniqueness replacement

`0004` defines `applications_candidate_job_key UNIQUE (candidate_id, job_id)`. After duplicate preflight, replace it with:

```sql
-- NOT APPROVED FOR EXECUTION.
CREATE UNIQUE INDEX applications_not_deleted_candidate_job_uq
  ON public.applications (candidate_id, job_id)
  WHERE deletion_state <> 'deleted';
```

The predicate deliberately keeps pending, approved, in-progress, blocked, and failed applications occupying the pair. Only final `deleted` releases it. `create_application` must never resurrect a tombstone; it inserts a new application and lets the index enforce concurrent duplicate prevention.

Compatibility requirements: add the lifecycle default before changing uniqueness; deploy compatible readers/writers or gate approvals; resolve all duplicates before index creation; use forward recovery if index creation fails; do not cascade-delete or weaken restrictive FKs.

Tests: fresh/upgrade schema, duplicate preflight, active duplicate rejection, every non-deleted state blocking reapplication, completed reapplication, multiple tombstones, create/finalise race, no resurrection, and `abandoned` releasing the open-request slot without permitting a second active abandonment or a restore after execution starts.

### Dependency-safe replacement procedure

The old constraint must not be dropped before a replacement uniqueness guarantee exists. The reviewed migration should:

1. Inspect `pg_constraint`, `pg_indexes`, and `pg_index` to confirm the exact existing constraint/index backing `applications_candidate_job_key` and detect competing indexes.
2. Add `deletion_state` with a non-null default of `active`, validate the state check, and deploy compatible readers/writers before changing uniqueness.
3. Run the duplicate preflight and resolve/classify every duplicate under an approved data plan. Do not infer that duplicates are safe because one row is archived.
4. Create the new partial unique index while the old constraint remains active. If the new index cannot be built, leave the old constraint intact and perform forward recovery; do not drop protection.
5. Validate the new index and run concurrent insert tests. The old global constraint continues preventing the desired reapplication behavior during this compatibility window, but prevents a uniqueness gap.
6. Only after the new index is valid, application creation is compatible, and deployment gates are satisfied, remove the old normal unique constraint in the same reviewed migration window.
7. Immediately verify the new index, its predicate, duplicate behavior, and concurrent create/finalise race. If post-removal validation fails, stop writes and recover forward; do not claim migration success.

The finaliser and `create_application` both rely on the partial index under normal database concurrency. Application-side prechecks are advisory only and cannot replace the index.

### `create_application` compatibility gate

Before removing `applications_candidate_job_key`, M0 must inspect the complete deployed definition of `public.create_application` from the target catalog; the repository migration definition is evidence for design only and is not assumed to match production. The review must explicitly determine whether the function uses `ON CONFLICT (candidate_id, job_id)`, another named/existing constraint target, a query-time duplicate check, or another conflict-handling mechanism that depends on the full unique constraint.

If the deployed function uses a conflict target, it must be updated through a reviewed compatibility change to a form PostgreSQL can infer against `applications_not_deleted_candidate_job_uq`, including a compatible partial-index predicate where required. If its current conflict handling cannot safely use the partial index, the old constraint remains and a reviewed alternative must preserve database-level, concurrency-safe duplicate prevention and must never resurrect an application whose lifecycle is `deleted`. No application-side precheck is an acceptable substitute.

The compatibility gate is closed only after the deployed function definition, replacement index, and writer deployment are verified together. Required tests cover an existing active application; each of the six application lifecycle states separately (`active`, `deletion_pending`, `deletion_approved`, `deletion_in_progress`, `deletion_blocked`, and `deleted`); and request state `failed` must be tested by verifying that its associated application remains `deletion_blocked`. The suite also covers concurrent creation attempts for the same candidate/job pair and a create/finalise race. The old global constraint remains until the compatible function and replacement partial unique index are deployed and verified. Production catalog definition and behavior are authoritative; repository text alone cannot close this gate.

The preflight for step 1 should inspect the exact backing objects:

```sql
-- NOT APPROVED FOR EXECUTION.
SELECT c.conname, pg_get_constraintdef(c.oid) AS definition,
       c.convalidated
FROM pg_constraint c
JOIN pg_class t ON t.oid = c.conrelid
JOIN pg_namespace n ON n.oid = t.relnamespace
WHERE n.nspname = 'public'
  AND t.relname = 'applications'
  AND c.conname = 'applications_candidate_job_key';

SELECT indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename = 'applications'
  AND (indexname ILIKE '%candidate%job%' OR indexdef ILIKE '%candidate_id%job_id%');
```

The old constraint is removed only after the new partial index has been created and validated, compatible writers are deployed, and concurrency tests pass. No interval may exist in which neither uniqueness mechanism is active.

## 5. M2 — deletion requests and human decisions

### Request table

Propose `application_deletion_requests` with:

- `id uuid primary key`;
- `application_id uuid NOT NULL REFERENCES applications(id) ON DELETE RESTRICT`;
- `requester_profile_id uuid NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT`;
- bounded non-null `request_idempotency_key`, unique;
- bounded non-whitespace `reason`;
- non-null request state: `pending`, `approved`, `rejected`, `cancelled`, `executing`, `blocked`, `failed`, `abandoned`, `completed`;
- separate `decided_by`, `decided_at`, `decision`, and `decision_reason` fields for both approval and rejection;
- `cancelled_by`, `cancelled_at`, `cancellation_reason`;
- bounded unique `abandonment_idempotency_key`, nullable until abandonment is requested;
- nullable `execution_id`, added after executions exist;
- `created_at`, `updated_at`, `completed_at`.

The request-state transition rules are explicit:

| Current request state | Allowed transition | Conditions |
|---|---|---|
| `pending` | `approved`, `rejected`, `cancelled` | Existing separation-of-duties and reason checks. |
| `approved` | `executing`, `abandoned` | Claim or abandonment is locked and concurrency-safe. Abandonment requires an active administrator and a mandatory reason. |
| `executing` | `blocked`, `failed`, `completed` | Controlled executor/finaliser transitions only. |
| `blocked` / `failed` | `executing` or controlled recovery state | Only after reconciliation; no implicit restoration. |
| `abandoned` / `rejected` / `cancelled` / `completed` | none | Terminal states. |

`abandoned` is a terminal request state, not an application lifecycle state and not a restore API. Only an active administrator other than the requester may abandon an `approved` request before any destructive execution stage starts and before any irreversible external action occurs. The RPC requires a non-blank bounded reason, records the actor and timestamp, appends an immutable `deletion_abandoned` audit event, sets the request to `abandoned`, and returns the application to `active` in the same locked transaction. That transition is allowed only when no execution has started and no external action has an irreversible or uncertain outcome. The request then no longer occupies the open-request uniqueness slot. If destructive work has started, or an irreversible/uncertain external action exists, abandonment and restoration to `active` are prohibited; the request remains `blocked` or proceeds through controlled recovery/reconciliation.

Abandonment has its own idempotency scope, separate from request and execution idempotency. `abandonment_idempotency_key` is stable for the operation. Its exact semantic payload is `(request_id, authenticated_admin_actor_id, normalized_reason, operation_intent = 'abandon_approved_deletion')`. The same key with the identical payload returns the canonical abandoned result and does not append another audit event. The same key with a different actor, reason, request, or intent is rejected. Concurrent identical calls serialize on the request and key, producing one canonical abandonment and one `deletion_abandoned` event. Different keys cannot abandon an already terminal request or restore an application after execution begins. The idempotency record, audit event, request state, and application lifecycle transition commit atomically; rollback commits none of them.

Open-request uniqueness is exactly:

```sql
-- NOT APPROVED FOR EXECUTION.
CREATE UNIQUE INDEX application_deletion_open_request_uq
  ON public.application_deletion_requests (application_id)
  WHERE state IN ('pending', 'approved', 'executing', 'blocked', 'failed');
```

Rejected, cancelled, and completed requests release the slot. Failed requests remain open until reconciled/retried or explicitly terminally resolved.

### Exact request idempotency semantics

The request idempotency key has a semantic payload consisting of application ID, authenticated actor/profile ID, normalized reason, and the applicable policy version:

- same key + same actor + exact semantic payload returns the canonical original request and emits no duplicate request audit event;
- same key + a different actor or any different payload is rejected, with no new request or audit event;
- concurrent same-key calls serialize on the key/application and produce one canonical row;
- different keys cannot bypass the open-request partial unique index; one call succeeds and the other fails/replays according to the open request;
- a retry of a request is not a new deletion request and never creates a second audit event for the same successful replay.

Execution idempotency is separate: same execution key, request, application, and executor intent returns the canonical claim; a different actor/identity, request, application, lease, or semantic payload is rejected. A legitimate retry after `blocked`/`failed` uses a new execution key only after reconciliation; the database allocates the next attempt number and the executor cannot supply, skip, or reuse it.

Stage-event idempotency is separate again: same execution, event key, stage, event type, database-assigned attempt, provider operation key, and outcome returns the original immutable event; any mismatch is rejected. A retry appends new events under a new database-assigned attempt and sequence. If an external outcome is uncertain, the provider operation key is reconciled or reused where supported before any new provider operation is allowed.

### Audit events and RPCs

`application_deletion_audit` is append-only, with request/application IDs, event type, user/system actor, bounded reason/outcome codes, allow-listed removed-category codes, and timestamps. A trigger rejects update/delete; grants prevent direct DML. It must not contain CV text, candidate contact data, signed URLs, tokens, credentials, raw provider payloads, or unbounded errors.

The audit event allow-list includes `deletion_requested`, `deletion_approved`, `deletion_rejected`, `deletion_cancelled`, `deletion_abandoned`, `execution_claimed`, `stage_started`, `stage_succeeded`, `stage_blocked`, `stage_failed`, `stage_reconciled`, `execution_completed`, and bounded recovery events. An exact replay of `abandon_approved_deletion` using the same abandonment key and semantic payload returns the canonical abandoned result without creating a second audit event; a mismatched actor, reason, state, intent, or execution condition is rejected.

Proposed human RPC contracts:

| RPC | Required checks and changes |
|---|---|
| `request_application_deletion(application_id, requester_profile_id, reason, request_idempotency_key)` | Server derives actor from authenticated session; DB validates active admin or assigned recruiter, `active` application, reason/key; locks application; inserts/replays request; sets `deletion_pending`; appends event. |
| `approve_application_deletion(request_id, admin_profile_id, reason)` | Active admin, not requester; request `pending`; lock request/application; record reviewer/time/approval; set request `approved`, application `deletion_approved`; no destructive work. |
| `reject_application_deletion(request_id, admin_profile_id, reason)` | Same separation; mandatory reason; record rejector/time; set request `rejected`, application `active`. |
| `cancel_application_deletion(request_id, actor_profile_id, reason)` | Requester’s own pending request or active admin; mandatory reason; set request `cancelled`, application `active`; approved/executing fails. |
| `abandon_approved_deletion(request_id, admin_profile_id, reason, abandonment_idempotency_key)` | Separate active admin; mandatory reason/key; exact replay/mismatch semantics; only `approved` before any destructive stage or irreversible/uncertain external action; lock/race-check; record actor/time and `deletion_abandoned`; atomically set request `abandoned` and application `active`. No restore operation is introduced. |
| `list_application_deletion_history(admin_profile_id, filters...)` | Active-admin-only sanitized pagination; no CV, candidate contact, signed URL, credentials, or raw payload. |

Every function uses `SECURITY DEFINER`, `SET search_path = ''`, fully qualified objects, bounded input, explicit revokes, and independent role/assignment/separation-of-duties checks. Human identity is bound by the Next.js server session before the RPC; a supplied profile ID alone is not cryptographic proof. The remaining server-session trust assumption is **UNRESOLVED** and must be accepted by security review or replaced with a stronger identity channel.

M2 prohibits destructive cleanup and ordinary cancellation of approved requests. Abandonment is the only approved-request exit before execution, and it is unavailable once destructive or irreversible external work has begun.

## 6. M3 — execution parent, immutable events, and executor trust

### Execution schema

Propose `application_deletion_executions` with execution UUID, restrictive request/application FKs, unique execution key, controlled summary state, database-owned next-attempt counter, database-owned next-event sequence counter, database-generated claim token, trusted executor identity reference, lease timestamps, bounded retry/error fields, and timestamps.

Propose `application_deletion_execution_events` with event UUID, execution/request/application IDs, attempt number, locked monotonic event sequence, allow-listed stage/event type, unique event idempotency key, claim token, trusted worker correlation, bounded provider reference/outcome/error, category codes, immutable timestamps, and a nullable restrictive `reconciles_event_id` self-reference for reconciliation events.

Event types include `attempt_created`, `stage_started`, `stage_succeeded`, `stage_blocked`, `stage_failed`, `stage_uncertain`, `stage_reconciled`, `attempt_completed`, and `execution_completed`. `execution_completed` is appended by the final transaction after the tombstone succeeds; it is not a mandatory prerequisite stage. Updates/deletes are rejected by a database trigger. Retries/reconciliations append new events. Latest stage outcome is derived by sequence and attempt; parent summaries are controlled projections, not caller assertions.

Event ordering and outcome rules are database-enforced:

- The execution row owns the next event sequence/counter. The event RPC locks that execution row before allocating the next value and inserts the event in the same transaction. Therefore concurrent writers cannot receive the same sequence, committed values are strictly monotonic for that execution, and the sequence is immutable. A failed transaction commits neither the event nor the counter advance.
- The claim/retry RPC locks the execution row before allocating an attempt. The database validates that the first attempt follows the approved request state and that every later attempt follows the preceding attempt's permitted terminal/reconciliation state (`blocked` or `failed` only after required reconciliation). It atomically increments the database-owned next-attempt counter, creates `attempt_created`, and returns the assigned attempt number to the trusted worker. The executor supplies no attempt number; numbers cannot be reused or skipped, and concurrent claim/retry calls serialize so only one valid next attempt is created. If the transaction fails, neither the counter nor `attempt_created` is committed.
- `attempt_created` is the only first event for an attempt. A stage may then move through `stage_started` to exactly one terminal outcome: `stage_succeeded`, `stage_blocked`, `stage_failed`, or `stage_uncertain`. `stage_reconciled` is allowed only as a reconciliation of a prior uncertain/failed event. `attempt_completed` is allowed only after every stage event in that attempt is terminal or explicitly reconciled. `execution_completed` is reserved for the final transaction and is not accepted from the ordinary event RPC.
- A database uniqueness rule or equivalent validated constraint permits at most one terminal event for a given `(execution_id, stage_id, attempt_number)` before reconciliation. The event RPC rejects a second conflicting terminal outcome, duplicate stage starts, skipped starts, stage events for an unknown policy stage, and events that do not match the captured policy. Historical events are immutable; a retry receives a new attempt number and appends new events.
- A reconciliation event carries `reconciles_event_id` with a restrictive self-reference to the original event. The RPC locks and validates that the referenced event belongs to the same execution, stage, attempt context, and provider operation, and that its outcome is `uncertain` or otherwise eligible for approved reconciliation. It never updates or deletes the original event. Missing, conflicting, or unresolved provider evidence remains a blocker.
- The finaliser groups events by stage and database-assigned attempt number, validates each attempt's immutable sequence ordering, and first rejects any conflicting terminal outcomes, invalid transition, duplicate terminal outcome, or reconciliation that lacks an eligible event from the exact attempt it resolves. It then evaluates the highest applicable attempt number for each mandatory stage. An earlier success cannot satisfy the stage if a later attempt has started and is incomplete, unresolved, uncertain, failed, or conflicting. A prior success is considered only when no later attempt supersedes it, or when the later attempt reaches a policy-valid terminal/reconciled outcome. Event sequence orders evidence within an attempt; it cannot replace the database-assigned attempt number when deciding which attempt is authoritative.

### Database-owned mandatory-stage policy

The executor must not supply the stage list or declare a stage optional. Add a database-owned policy parent and registry. `application_deletion_policy_versions` has `policy_version` as its primary key, activation/retirement timestamps, and an immutable policy status. `application_deletion_stage_policies` has `policy_version NOT NULL` with a restrictive FK to the policy-version parent, `stage_id NOT NULL` bounded text with an allow-list check, `is_mandatory NOT NULL`, bounded `evidence_class NOT NULL` with an allow-list, allowed terminal event types, timestamps, and `PRIMARY KEY (policy_version, stage_id)`.

An execution captures exactly one non-null `policy_version` through a restrictive FK to `application_deletion_policy_versions`. The claim RPC selects an active policy version; the executor cannot select arbitrary stages or a policy version. A policy version is created once, activated only after review, retired only for new executions, and never updated/deleted while referenced by an execution. Existing executions preserve their captured policy and stage definitions. The finaliser fails closed if the parent, any required stage definition, or evidence-class definition is missing or inconsistent.

The initial proposed stage identifiers are:

| Stage | Mandatory status | Successful evidence |
|---|---|---|
| `block_new_work` | Mandatory | Database guard active and recorded. |
| `cancel_processing` | Mandatory | All safely cancellable jobs terminal/cancelled; active external work separately reconciled. |
| `reconcile_processing` | Mandatory | No unresolved processing lease/provider outcome. |
| `reconcile_email` | Mandatory | Pending work cancelled and submitted/uncertain outcomes confirmed or policy-approved. |
| `reconcile_integration` | Mandatory | No active sync and provider outcome reconciled; unresolved is not success. |
| `verify_storage` | Mandatory | All trusted CV paths validated against the verified bucket/application mapping. |
| `delete_storage` | Mandatory when CV objects exist | Per-object confirmed deletion or verified already-absent result. |
| `verify_tombstone_ready` | Mandatory | Database-owned retention policy, FK dependencies, and all prerequisites for the final database transaction are validated; no irreversible database minimisation occurs here. |

Provider/legal requirements may change which stage is mandatory, but no change is allowed by the executor. A future reviewed migration creates a new policy version; it does not mutate the policy used by an existing execution. Unknown, missing, duplicate, or out-of-policy stage events are rejected by the event RPC. Duplicate events with the same idempotency key are exact replays only; duplicate terminal outcomes with different keys are invalid unless they are a defined reconciliation event. The finaliser derives the required stage set by selecting the execution’s stored policy version and current application facts (for example, `delete_storage` is required when trusted CV rows exist), then applies the highest database-assigned attempt rule and validates that attempt’s complete event history per required stage. Policy lookup failure blocks finalisation.

### Executor RPCs

| RPC | Contract |
|---|---|
| `claim_application_deletion(request_id, execution_key, lease_seconds)` | Executor-only; locks rows; accepts approved or reconciled blocked/failed retryable request; creates/reuses execution and fencing token; database allocates the next attempt number and emits `attempt_created`; caller cannot provide an attempt number. |
| `renew_application_deletion_lease(execution_id, claim_token, lease_seconds)` | Valid trusted identity/token/lease only; stale/expired claims fail. |
| `record_deletion_event(execution_id, claim_token, event_key, stage, type, evidence...)` | Validates identifiers, lease, database-assigned attempt binding, event order, allow-lists, and reconciliation references; exact replay returns event; mismatch fails. The caller cannot choose the attempt number or authoritative outcome. |
| `mark_deletion_blocked(execution_id, claim_token, blocker_code, evidence)` | Appends blocked event and maps request/application to blocked/deletion_blocked. |
| `retry_application_deletion(request_id, execution_key, reconciliation_evidence)` | Only after blocked/failed evidence is reconciled; locks the execution, validates the preceding attempt state, allocates exactly the next database-owned attempt number, and appends new events without history overwrite. |
| `reconcile_deletion_external_outcome(event_id, evidence...)` | Trusted adapter or explicitly authorized reconciliation; unresolved remains blocked. |
| `recover_expired_deletion_execution(execution_id)` | Fences expired worker and records recovery; does not infer provider success. |

Execution functions are revoked from `PUBLIC`, `anon`, and `authenticated`, then granted only to the separately managed trusted executor/recovery identity. A free-text worker ID is not authentication. The database issues the claim token/lease; every event checks executor identity, token, expiry, execution/request/application IDs, lifecycle, and idempotency.

### Concrete executor authentication boundary

Human administrators authenticate through the existing Supabase session at the Next.js server boundary; the server derives the profile through `read_profile_for_auth_user`. That identity is appropriate for request/decision/cancellation RPCs, not for executor claims.

For the executor, the database must authenticate the initial `claim_application_deletion` caller through a separately managed trusted process identity, not a supplied worker string, service-role possession alone, or a claim token (the token is issued only after authentication). Viable models are:

1. **Dedicated server-side database role/connection:** a separately stored credential is available only to the executor deployment; `claim_application_deletion` is executable only by that role, with an explicit grant and all ordinary roles revoked. The database derives the trusted role from the connection and creates the claim token/lease. This model is technically compatible with PostgreSQL/Supabase role grants, but the repository does not verify that a dedicated deployable executor or credential-management path exists.
2. **Narrow authenticated executor endpoint:** a server-only endpoint authenticates a workload identity using a separately managed secret or platform identity, then calls the restricted RPC over a connection whose role is known. The endpoint must not accept a browser/user session as executor identity. This is a proposed control; Vercel/n8n support and workload identity are unverified.
3. **n8n invocation:** not accepted as a trusted model until credential scope, workflow authentication, concurrency, and secret isolation are independently verified. n8n must not receive unrestricted service-role credentials.

No executor authentication model is verified by this repository. Therefore executor authentication is an **UNRESOLVED architecture/operations blocker** for M3 and M6. Subsequent RPCs bind to the authenticated role/workload identity plus database-issued execution ID, claim token, and lease. Ordinary server processes cannot impersonate the executor because they lack the executor grant/credential; a claim token alone is rejected without the trusted connection identity and current lease.

**UNVERIFIED:** repository evidence does not establish a dedicated executor runtime, Vercel timeout/retry behavior, n8n credential scope, or safe invocation path. Do not assume Vercel Free, n8n trial/free, or a general service-role credential is suitable. Destructive execution remains disabled.

## 7. M4 — existing application and worker path guards

| Path | Existing evidence | Required database/trusted-worker guard |
|---|---|---|
| Creation | `0004` `create_application` | Never resurrect deleted rows; insert new row; active-only index handles races. |
| Dashboard list/detail/metrics/search | `0012`, `0015`, application queries/routes | Ordinary projection only `active`/`deletion_pending`; approved admin deletion context only; in-progress/blocked/deleted return no ordinary data. |
| Status | `0007` `change_application_status`, actions | Allow only active/pending; reject approved/in-progress/blocked/deleted. |
| Assignment | `0007` `assign_application`, assignment action | Same lifecycle guard; no assignment after approval. |
| Assessments/overrides | `0006`, `0013`, `0016` | Reject approved/in-progress/blocked/deleted; fence stale completion. |
| Processing enqueue/claim/complete/retry/recovery | `0008` | Stop new work after approval; cancel safe queued jobs; validate claim token/generation. |
| Email creation/claim/dispatch/retry | `0010` | Prevent disclosure, cancel safe work, fence claims, reconcile submitted/uncertain intents. |
| Integration request/approval/claim/complete/reconcile | `0009`, integration source/approval code | Reject new work for deleting applications; reconcile active/uncertain tasks. |
| Candidate/application summaries | `0015`, components | Candidate remains intact but deleted application routes expose no candidate data. |
| Admin history | New dedicated RPC/route | Active admin only, minimal sanitized projection. |

M4 must be deployed compatibly before approvals are enabled. UI hiding is not protection.

## 8. M5 — retention, minimisation, and external adapters

M5 depends on legal/compliance approval; no retention period or legal basis is invented here.

Every category has an explicit disposition. “Retained under restricted access” is a tombstone/minimisation decision, not a claim that the data is erased. “Eligible for controlled anonymisation” means only through a separately designed, integrity-preserving operation approved for that exact table and relationship. An unresolved row blocks destructive execution.

| Category | Disposition | M5/M6 consequence and integrity condition |
|---|---|---|
| Candidate profile and candidate-to-application linkage | **UNRESOLVED — deletion blocker** | The shared candidate profile is not deleted by application deletion. Whether the linkage may be anonymised or must remain as a restricted tombstone requires legal/compliance and FK review. |
| Application row and application-specific fields | **Retained under restricted access** | Keep the application row as a restricted tombstone with lifecycle guards. Clear or replace fields only where the approved policy names the field and all restrictive FKs/triggers permit it. |
| CV files in Storage | **UNRESOLVED — deletion blocker** | Deletion is eligible only after ownership, bucket, provider idempotency, and confirmed/absent outcomes are verified. An uncertain provider result blocks finalisation. |
| CV version metadata and extracted text | **Retained under restricted access; controlled anonymisation is unresolved** | `assessments.cv_version_id` and `processing_jobs.cv_version_id` reference the CV version with restrictive integrity. Do not delete or null metadata/text while those rows reference it. A future design must either preserve a restricted version, add an approved integrity-preserving replacement/provenance mechanism, or obtain legal approval to retain it; no FK bypass is proposed. |
| Application answers | **UNRESOLVED — deletion blocker** | Delete/anonymise only through a reviewed operation that respects application/job-question FKs and any append-only protections. M6 cannot assume answers are disposable. |
| Consent records | **Retained under restricted access** | Preserve immutable consent evidence unless legal/compliance approves a specific minimisation mechanism that satisfies its trigger and restrictive references. |
| Assessments and assessment overrides | **Retained under restricted access** | Existing records are historical/append-only or referenced by other records. CV-derived content may be separately eligible only after the CV dependency design is approved; no assessment deletion or trigger bypass is allowed. |
| Status history, assignment history, and activity logs | **Retained under restricted access** | Preserve append-only history and restrict ordinary views. No update/delete shortcut is permitted. |
| Processing jobs and payloads/errors | **Retained under restricted access; controlled anonymisation unresolved** | Cancel/reconcile operational work and retain bounded evidence. Payload/error redaction requires a table-specific integrity and worker-recovery design. |
| Email tasks and dispatch intents | **Retained under restricted access** | Cancel safe unsent work and reconcile submitted/uncertain work. Sent mail cannot be recalled; payload/recipient minimisation requires a reviewed mechanism and provider/legal approval. |
| Integration tasks, attempts, and reconciliation records | **Retained under restricted access** | Reconcile provider state and retain sanitized evidence. Deletion/redaction is unresolved while external copies and restrictive references remain. |

The Storage adapter must validate bucket/object ownership from trusted `cv_versions.storage_path`, reject browser paths and cross-application objects, distinguish confirmed/absent/partial/unknown outcomes, use provider idempotency where supported, and record bounded evidence. A missing object, timeout, or uncertain response is not automatically success. Deleting a database CV row is not proof of Storage deletion.

M5 stages perform external cleanup/reconciliation and verify that the approved retention policy and database dependencies permit finalisation. They must not perform irreversible database minimisation. M6 may execute only category operations explicitly marked approved by the final, versioned retention policy and supported by the relevant table triggers and restrictive FKs. The categories above that are retained or unresolved are not silently erased. The `verify_tombstone_ready` stage records readiness evidence only; it does not mutate retained application data. The final design must never claim that all personal data is erased merely because the application is hidden or tombstoned.

## 9. M6 — finalisation and destructive execution gate

The finaliser accepts execution ID, claim token, and bounded correlation only. It does not trust caller-supplied completed-stage or removed-category lists.

Under request/execution/application locks it verifies:

1. IDs agree across request, execution, and application.
2. Trusted executor identity, fencing token, lease, request state, and application lifecycle are valid.
3. Every mandatory stage has immutable persisted evidence.
4. The latest valid outcome for each mandatory stage is success or approved reconciliation.
5. No mandatory stage is failed, unresolved, or uncertain.
6. Required external Storage/email/integration confirmations exist.
7. The execution's immutable policy version exists and its database-owned mandatory-stage registry defines the required stage set; the caller cannot add, remove, or downgrade stages.
8. The approved retention policy and cleanup categories are satisfied by validated stage evidence; removed categories are derived, not supplied.
9. No missing, duplicate, unknown, out-of-policy, failed, unresolved, or uncertain mandatory stage event remains.
10. No different request has already completed the application.
11. Every proposed database operation is present in the captured approved retention policy and is permitted by the target table's immutable triggers, restrictive FKs, and dependency graph; otherwise finalisation fails closed.

For each mandatory stage, the finaliser first identifies the highest database-assigned attempt number that exists for that stage. It validates that attempt's complete event history and immutable sequence before considering any earlier attempt. If the latest attempt is incomplete, unresolved, uncertain, failed, or conflicting, finalisation fails closed even when an earlier attempt succeeded. A prior success may satisfy the stage only when no later attempt exists, or after the later attempt reaches a policy-valid terminal or reconciliation outcome linked to the exact eligible event and attempt. The finaliser never chooses an outcome by highest event sequence alone and never accepts an executor-supplied attempt number or stage result.

Removed categories are derived from verified persisted events and a database-owned policy allow-list. Same-request replay after `deleted` returns the existing completed result; mismatched requests fail closed.

The final transaction locks all rows, revalidates the captured policy and mandatory-stage evidence, performs only policy-approved and integrity-supported database cleanup/minimisation atomically, sets `applications.deletion_state = 'deleted'`, `deleted_at`, and `deleted_by_request_id`, clears/replaces approved tombstone fields, marks request/execution complete, and appends the `execution_completed` event and completion audit in the same transaction. It cannot delete immutable history, bypass restrictive FKs, or erase a category marked retained or unresolved. That completion event is evidence of successful finalisation, not a prerequisite stage. External operations are not transactionally rolled back; unknown outcomes block before this transaction. Same-request retries after commit return the canonical completed result without inserting another completion event. Destructive execution remains disabled until M0–M5, legal approval, and operational tests are approved.

## 10. Foreign-key creation order

All relevant FKs use `ON DELETE RESTRICT`.

1. Add lifecycle columns and nullable relationship columns.
2. Create requests with `application_id → applications.id` and profile FKs.
3. Add request checks and open-request index.
4. Create executions with `request_id → requests.id` and `application_id → applications.id`.
5. Add nullable `requests.execution_id → executions.id` after executions exist.
6. Create immutable events, audit, and reconciliation tables.
7. Add `applications.deleted_by_request_id → requests.id` after requests exist.
8. Add consistency checks requiring matching request/execution/application IDs.
9. Validate/backfill only approved existing relationships.

Pending requests have no execution, so `execution_id` remains nullable. Finalisation locks all three records, verifies equality, writes links and completion atomically, and never deletes a referenced record.

## 11. Security and grants matrix

| Function/table class | Ordinary roles | Trusted path | Controls |
|---|---|---|---|
| Human request/decision/history RPCs | No direct table/RPC execution from browser roles. | Reviewed server-side authenticated path. | Session-derived actor, active role/assignment, separation of duties, locks, safe `search_path`, bounded input. |
| Executor claim/event/retry/reconcile/finalise | Revoke `PUBLIC`, `anon`, `authenticated`. | Separately managed executor identity only. | Token/lease/fencing, trusted identity, state/ID checks, idempotency. |
| Event/audit tables | Revoke DML. | Controlled RPC owner inserts only. | Append-only trigger and allow-lists. |
| Admin history | Revoke direct reads. | Active-admin-only server RPC. | Sanitized projection, no raw payload/PII/secrets. |

Every `SECURITY DEFINER` function uses `SET search_path = ''`, fully qualified objects, explicit owner, independent checks, and explicit grants/revokes. Existing application mutation RPCs must receive lifecycle guards; UI state is not authorization.

## 12. Test strategy

### Static/local

Check lifecycle values, partial predicates, restrictive FKs, grants/revokes, safe `search_path`, no service key in client code, RPC state guards, separate idempotency scopes, database-owned attempt allocation, rejection of caller-supplied attempt numbers/outcomes, and finaliser refusal to trust caller stage/category claims.

### Supabase database environment

Test fresh/upgrade migrations, duplicate preflight, open-request concurrency, request/decision replay and cross-actor misuse, self-approval, assignment enforcement, state visibility/write guards, circular FKs, append-only event rejection, stale tokens, lease expiry, serialized concurrent claim/retry, rollback of failed attempt allocation, no skipped/reused attempt numbers, event binding to the database-assigned attempt, invalid transition rejection, exact reconciliation references, finaliser rejection of missing/failed/uncertain evidence, candidate preservation, no cascade, no resurrection, and reapplication only after completed deletion.

### Provider/operations environment

Test partial/already-absent/timeout/cross-application Storage results, uncertain email/Sheets outcomes, worker crash at each stage, duplicate executor calls, stale worker completion, lease recovery, idempotent provider retries, abandonment races against claim/destructive-stage start, and an earlier successful attempt followed by a later incomplete, failed, uncertain, or conflicting attempt. These cannot be proven by repository-static tests.

## 13. Deployment and compatibility plan

1. Verify migration history and M0 data preflight.
2. Deploy lifecycle-compatible readers/writers before enabling requests.
3. Deploy all database lifecycle guards before enabling approvals.
4. Deploy M2 request/decision foundation with execution disabled.
5. Deploy and test M3 executor identity, lease/fencing, events, and recovery.
6. Verify M5 Storage/provider adapters and retention policy.
7. Run upgrade, grant, crash, and reconciliation tests.
8. Enable approvals only after guards are active; enable destructive execution only after all gates close.

Rollback is forward recovery. Do not restore the global uniqueness constraint after tombstones/reapplications exist. Failed execution remains blocked/retryable; it does not restore ordinary access after destructive work starts.

## 14. Unresolved decisions and approval gates

| Required decision/evidence | Why it matters | Blocks | Resolver/evidence |
|---|---|---|---|
| Production migration history and `0018` status | Selects migration number and deployed shape. | Migration application/execution. | DBA/deployment inventory. |
| Human-session trust assumption | Profile ID alone is not human proof. | Security and migration approval. | Security review or stronger identity channel. |
| Executor identity/credentials/runtime | Service-role possession is not sufficient trust. | M3/M6/destructive execution. | Operations/security secret/grant/runtime evidence. |
| Legal retention/field policy | Controls immutable/assessment/consent treatment. | M5/finalisation. | Legal/compliance approval. |
| Candidate linkage in tombstone | Relationship may remain identifying. | Final tombstone design. | Legal decision and FK review. |
| CV-version dependency and minimisation mechanism | Assessments and processing jobs reference CV versions restrictively. | Any CV metadata/text cleanup. | Schema dependency design and legal/compliance approval. |
| Immutable history and append-only protections | Consent, assessments, overrides, histories, and integration evidence cannot be casually deleted or rewritten. | Any cleanup of those categories. | Table-specific integrity review and approved policy. |
| Storage bucket/object semantics | DB row deletion is not object deletion. | M5/M6. | Production Storage inspection and tests. |
| Worker deployment/fencing | Repository lacks worker runtime. | M3/M4/M6. | Operations inventory and recovery tests. |
| Email/Sheets reconciliation | External outcomes can be uncertain/non-recallable. | M5/M6. | Provider capability/evidence. |
| Backups/exports/provider retention | Local deletion may not erase external copies. | Execution/compliance sign-off. | Operations/legal inventory. |

## 15. Final migration-design verdict

The architecture is sufficiently specified to draft reviewed M0–M6 migrations, but not to apply them or enable destructive execution. Lifecycle/uniqueness, request structure, event ledger, FK order, RPC responsibilities, and validation gates are defined. Implementation remains conditional on migration-history verification, duplicate-data preflight, legal retention decisions, human/executor trust approval, Storage/provider verification, worker recovery tests, and deployment compatibility gates.

### Phase 1.4.2 consistency review

- `verify_tombstone_ready` replaces the circular `finalise_tombstone` stage; the final `execution_completed` event is appended only by the successful final transaction.
- `minimise_data` is not an execution stage. External cleanup/reconciliation and readiness verification occur before M6; irreversible database minimisation occurs only inside the final transaction.
- M0 sequence inspection covers `USAGE`, `SELECT`, and `UPDATE`; function ACL inspection uses `aclexplode` and explicitly handles PostgreSQL `PUBLIC` ACL entries and default ACLs.
- M0 table ACL review also requires role memberships/inheritance, effective privilege resolution, ownership paths, and `pg_default_acl` custom-default inspection; direct `aclexplode` rows alone are not treated as a complete effective-privilege assessment.
- The stage policy uses a policy-version parent plus `PRIMARY KEY (policy_version, stage_id)` for stage definitions. Each execution captures one restrictive policy version, and historical policies are immutable while referenced.
- Finalisation derives mandatory stages and removed categories from the captured database policy and persisted evidence; no executor-supplied stage/category list is trusted.
- Uncertain outcomes, missing policy definitions, invalid/duplicate events, and failed prerequisites block finalisation.
- `abandoned` is terminal, releases the open-request slot, requires active-admin actor/time/reason audit evidence, and can restore the application to `active` only before execution or irreversible external work; no general restore operation exists.
- Abandonment has a separate stable idempotency key and atomic request/audit transition; exact replays do not create duplicate audit events and mismatches are rejected.
- Retained and unresolved categories are not erased by M6; CV metadata/text remains protected while assessments or processing jobs reference its version, and any safe minimisation mechanism is a separate design dependency.
- M0 inventories existing application, assessment, processing, email, integration, and proposed deletion RPCs by exact identity arguments and effective ACL, rather than inspecting deletion-named functions only.
- Event sequences are allocated under an execution-row lock; invalid transitions, conflicting terminal outcomes, and unvalidated reconciliation references block finalisation rather than being resolved by highest sequence alone.
- Attempt numbers are allocated by the database under the same execution-row lock, are bound to immutable events, and cannot be supplied, skipped, or reused by the executor.
- The finaliser evaluates the highest database-assigned attempt per stage and rejects incomplete or conflicting later attempts even when an earlier attempt succeeded.
- Executor authentication remains unresolved until a supported trusted runtime/credential model is independently verified.
- No cascade deletion or weakening of restrictive foreign keys is introduced; destructive execution remains disabled until all gates close.

### Phase 1.4.1 consistency review

- Executor authentication is explicitly unresolved; worker IDs, service-role possession, and claim tokens are not independently sufficient initial authentication.
- Mandatory stages come from a database-owned, versioned registry captured by the execution, never from executor input.
- Request, execution, and stage idempotency have separate semantic replay/mismatch rules and concurrency protection.
- M0 privilege review covers table grants, sequence usage, RLS enabled/forced state, policies, function ownership, security-definer status, and execute grants; function grants alone are not treated as table safety.
- The old application uniqueness constraint remains until the replacement partial index is built, validated, and protected by compatible writers.
- Finalisation derives stage success and removed categories from persisted policy-validated evidence, never caller-supplied lists.
- No cascade deletion or weakening of restrictive foreign keys is introduced.
- Destructive execution remains disabled until all legal, deployment, Storage, worker, provider, identity, and operational gates close.
