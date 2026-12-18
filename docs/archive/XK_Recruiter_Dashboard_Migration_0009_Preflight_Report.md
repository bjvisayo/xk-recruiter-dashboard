# XK Recruiter Dashboard — Migration 0009 Preflight Report

**Phase:** Phase 1 — read-only database architecture inspection  
**Scope:** Repository-defined Supabase implementation in migrations 0001–0008  
**Contract reviewed:** `docs/XK_Recruiter_Dashboard_n8n_Integration_Contract_v1.7.8.md`  
**Status:** Read-only inspection; migration 0009 is not implemented

## 1. Executive summary

The repository is ready for migration 0009 design, but not yet ready for
implementation without resolving several design prerequisites. Migrations
0001–0008 provide the core agency, job, candidate, application, CV,
assessment, history/audit, and processing-queue foundations. They do not yet
contain an integration destination registry, synchronization task model,
provider-attempt history, reconciliation history, or integration RPCs.

The existing implementation is intentionally server-side: the business tables
and `processing_jobs` are revoked from the ordinary Supabase roles, and trusted
RPCs are granted to `service_role`. No separate worker database role is
defined in the inspected migrations. The approved contract therefore requires
an explicit application-server boundary for the `service_role` credential and
an allowlisted worker endpoint for n8n.

The principal schema facts affecting migration 0009 are:

- This is a one-agency-per-Supabase-project design. Existing operational tables
  do not carry an `agency_id`.
- `agency_settings.id` is a real UUID primary key, but it is a singleton
  settings row identified by `singleton_key = 'agency'`, not a general tenant
  registry.
- Applications are associated to jobs and candidates, but there is no existing
  application-to-agency foreign key. Agency association is currently the
  project boundary.
- Migration 0008 supplies claim-token and lease fencing that the integration
  worker design can follow; it does not provide integration-specific queue
  records or destination ownership.
- No RLS policies are created by migrations 0001–0008. Table access is instead
  restricted with explicit `REVOKE ALL` statements and narrowly granted
  `SECURITY DEFINER` functions.

The inspected contract file itself still contains the header
`PROPOSED — NOT YET APPROVED`; this report records that repository fact while
treating the user instruction that v1.7.8 is formally approved as the intended
architecture baseline. The contract file was not modified.

## 2. Files inspected

### SQL migrations

| Migration | File | Purpose stated by migration | Size |
|---|---|---|---:|
| 0001 | `supabase/migrations/0001_foundation_helpers.sql` | Foundation helper functions and timestamp utility | 5,839 bytes |
| 0002 | `supabase/migrations/0002_profiles_and_agency.sql` | Profiles and singleton agency settings | 3,484 bytes |
| 0003 | `supabase/migrations/0003_jobs_and_versions.sql` | Jobs, job versions, criteria, questions, publication guards | 17,035 bytes |
| 0004 | `supabase/migrations/0004_candidates_and_applications.sql` | Candidates and applications | 14,031 bytes |
| 0005 | `supabase/migrations/0005_cv_answers_and_consent.sql` | CV versions, answers, and consent records | 18,524 bytes |
| 0006 | `supabase/migrations/0006_assessments_and_overrides.sql` | Assessments, assessment safeguards, and overrides | 29,843 bytes |
| 0007 | `supabase/migrations/0007_history_and_audit.sql` | Status/assignment history and activity audit | 37,579 bytes |
| 0008 | `supabase/migrations/0008_processing_jobs.sql` | Processing queue, claim/lease handling, retries, and recovery | 34,966 bytes |

### Architecture baseline

- `docs/XK_Recruiter_Dashboard_n8n_Integration_Contract_v1.7.8.md`

No live Supabase catalog, connection, SQL execution, or environment-variable
inspection was used. Any property not present in these repository files is
marked **unverified** below.

## 3. Existing tables and relevant columns

### Foundation and agency

#### `public.profiles` (0002)

- `id uuid` primary key and foreign key to `auth.users(id)` with `ON DELETE
  RESTRICT`.
- `full_name text NOT NULL`, `email text NOT NULL`.
- `role text NOT NULL`, constrained to `admin` or `recruiter`.
- `is_active boolean NOT NULL DEFAULT true`.
- `created_at`, `updated_at` with timestamp maintenance trigger.
- Unique email index: `profiles_email_idx`.

This is the existing profile source for Admin/recruiter role checks. It is not
an authentication profile for every possible Supabase role, and migration 0012
is still designated for authentication-profile work by the approved sequence.

#### `public.agency_settings` (0002)

- `id uuid NOT NULL DEFAULT gen_random_uuid()` — **primary key**.
- `singleton_key text NOT NULL DEFAULT 'agency'` — unique and constrained to
  exactly `agency`.
- `agency_name text NOT NULL`.
- `logo_path text`, `primary_color text NOT NULL`, `accent_color text NOT NULL`.
- `contact_email text NOT NULL`, `contact_phone text`, `website_url text`.
- `timezone text NOT NULL`.
- `default_cv_max_bytes bigint NOT NULL DEFAULT 10485760`.
- `default_ai_provider text NOT NULL DEFAULT 'gemini'`, constrained to
  `gemini`.
- `created_at`, `updated_at` with timestamp maintenance trigger.

There is no existing agency registry or `agency_id` column on the business
tables. The contract’s one-agency-per-Supabase-project boundary is therefore
the only verifiable existing ownership model. If migration 0009 uses an
`agency_settings_id` foreign key, it must reference this actual
`agency_settings(id)` primary key and must not assume a separate tenant table.

### Jobs and assessment inputs (0003)

#### `public.jobs`

Relevant fields include:

- `id uuid` primary key.
- `job_ref text` unique.
- `title text NOT NULL`, department/location/employment fields, and job
  `status`.
- `default_recruiter_id uuid` and `created_by uuid`, both profile references.
- `published_at`, `closed_at`, `current_job_version_id`, and timestamps.

#### `public.job_versions`

- `id uuid` primary key; `job_id uuid NOT NULL` references `jobs(id)`.
- `version_number` with per-job uniqueness.
- Snapshot fields for title, department, location, employment type,
  description, responsibilities, requirements, assessment instructions.
- `threshold_shortlist_min`, `threshold_maybe_min`, and nullable
  `min_evidence_coverage_percent`.
- Publication actor/time fields and timestamps.

Publication and current-version guards prevent invalid publication and version
replacement. The current job-version relationship is enforced with a
composite foreign-key design so the current version belongs to the same job.

#### `public.job_criteria` and `public.job_questions`

Both are version-owned child tables. They contain weighted criteria and
structured screening questions respectively, with sort-order and required
flags. Guards prevent mutation of published job-version children.

### Candidates and applications (0004)

#### `public.candidates`

- `id uuid` primary key.
- Required first/last name and email, with generated/normalized email support.
- Contact/profile fields, archive flag, and timestamps.
- Self-reference for candidate merges through
  `merged_into_candidate_id`.

#### `public.applications`

- `id uuid` primary key; `application_ref text` unique.
- `candidate_id uuid NOT NULL` references `candidates(id)`.
- `job_id uuid NOT NULL` references `jobs(id)`.
- `applied_job_version_id` references a job version in the same job through
  composite referential integrity.
- Optional `assigned_recruiter_id` and `created_by` profile references.
- `source`, `source_details`, recruitment `status`, archive flag, withdrawal
  fields, and timestamps.

There is no agency column on candidates or applications. Under the existing
architecture, an application’s agency is the agency of its Supabase project.
Cross-agency operation cannot be modeled safely inside one database from the
existing schema without introducing a new tenant/agency relationship.

### CV, answers, and consent (0005)

#### `public.cv_versions`

Application-owned CV records include `id`, `application_id`, version number,
storage path, original filename, MIME type, file size, current-version flag,
extraction status, extracted text, extraction error, uploader, and timestamps.
MIME checks cover PDF and DOCX. Composite identity `(id, application_id)` is
used by later foreign keys, and a partial uniqueness rule limits the current
CV per application.

#### `public.application_answers`

Application/job-question answers contain answer text or JSON and are validated
against the application’s job version.

#### `public.consent_records`

Consent rows link candidate and application, record consent type/basis/policy
version, capture method and actor information, and enforce candidate/application
consistency. Immutability is guarded by trigger.

### Assessments and overrides (0006)

#### `public.assessments`

The implemented assessment record already includes the fields required by the
assessment architecture; they are not merely proposed. Relevant fields are:

- Identity/context: `id`, `application_id`, `cv_version_id`, `job_version_id`,
  `assessment_number`.
- Execution state: `status`, `provider`, `model_name`, `prompt_version`,
  `output_schema_version`, `started_at`, `completed_at`.
- Threshold/evidence: `threshold_shortlist_min`, `threshold_maybe_min`,
  `evidence_coverage_percent`, `evidence_coverage_threshold_percent`.
- Results: `provider_overall_score`, `calculated_overall_score`,
  `provider_recommendation`, `ai_recommendation`, disagreement flags/details,
  calculation version, criterion results, strengths, gaps, missing information,
  screening questions, and `raw_output`.
- Review/failure: `requires_human_review`, `error_code`, `error_summary`.
- `created_by` and `created_at`.

Composite foreign keys ensure the CV and job version belong to the same
application context. Status, score, threshold, JSON-shape, completion, and
error-state checks are present. Update/delete guards protect immutable
assessment facts while permitting the explicitly supported state transition
path.

#### `public.assessment_overrides`

Overrides link to an assessment/application pair, record decision/reason,
deciding profile, and creation time. Update/delete guards make the override
history append-only.

### History and audit (0007)

- `application_status_history`: previous/new status, application, optional
  profile actor, reason, timestamp; initial-state uniqueness and status-shape
  checks.
- `assignment_history`: previous/new recruiter, application, actor, reason,
  timestamp; assignment-change checks.
- `activity_logs`: optional `actor_profile_id`, `actor_type`, action,
  entity type/id, summary, metadata, timestamp. `actor_type` is constrained to
  `user` and `system`, with an action whitelist and metadata/entity validation.

The history and audit records are intentionally append-only. Migration 0009
must preserve the migration-0007 actor vocabulary and action validation rather
than inventing incompatible actor types.

### Processing queue (0008)

#### `public.processing_jobs`

Relevant fields:

- Identity/context: `id`, `job_type`, `application_id`, nullable `cv_version_id`,
  nullable `assessment_id`.
- Operational state: `status`, `priority`, `attempt_count`, `max_attempts`,
  `available_at`, `completed_at`.
- Lease fencing: `locked_at`, `locked_by`, `lease_expires_at`, `claim_token`.
- Idempotency/errors: `idempotency_key`, bounded `last_error_code`, bounded
  `last_error_summary`.
- `created_at`, `updated_at`.

Supported queue types are `extract_cv` and `assess_application`. Shape checks
require the corresponding CV or assessment reference. Statuses include
`queued`, `processing`, `retry_wait`, `completed`, `needs_manual_review`, and
`failed`. Processing rows require a complete lock/lease/claim tuple; all
non-processing rows require those fields to be null.

Migration 0008 is the source of truth for worker fencing terminology:
`claim_token`, `locked_by`, and `lease_expires_at`. Migration 0009 should use
the same semantics for integration tasks and must not reuse `processing_jobs`
rows as a substitute for integration task history.

## 4. Foreign keys and relationship map

The verified relationship chain is:

```text
auth.users
  └─ profiles
       ├─ jobs.created_by / default_recruiter_id
       ├─ job_versions.published_by
       ├─ applications.created_by / assigned_recruiter_id
       ├─ cv_versions.uploaded_by
       ├─ assessments.created_by
       ├─ assessment_overrides.decided_by
       ├─ history actors
       └─ activity_logs.actor_profile_id

candidates ──< applications >── jobs ──< job_versions
                         ├──< cv_versions
                         ├──< application_answers
                         └──< assessments ──< assessment_overrides

applications ──< processing_jobs
cv_versions ──< processing_jobs
assessments ──< processing_jobs
```

The existing schema does not contain:

- `integration_destinations`;
- a destination-to-agency relationship;
- `integration_sync_tasks`;
- `integration_sync_attempts`;
- reconciliation history;
- Google account/spreadsheet/tab registry;
- a provider row locator;
- a stable hidden Sheets `application_id` column model.

Accordingly, migration 0009 must define these objects and their ownership
rules. Since one project represents one agency, destination ownership can be
enforced by a destination’s reference to the singleton `agency_settings(id)`
or by an equivalent project-bound invariant. It must not imply cross-project
or multi-tenant behavior that the existing schema does not support.

## 5. Existing indexes and constraints relevant to 0009

Existing protections include:

- Primary keys and unique business identifiers on profiles, agency settings,
  jobs, applications, and versioned records.
- Composite foreign keys that preserve application/job-version and
  application/CV/assessment context.
- Job publication/current-version and published-child immutability guards.
- Application status and withdrawal consistency checks.
- Assessment score/threshold/status/completion/error-shape checks.
- Append-only history, audit, consent, assessment, and override protections.
- `processing_jobs` unique idempotency index.
- `processing_jobs` claimable-work index ordered by availability, priority,
  and creation time.
- `processing_jobs` expired-lease index.
- Processing queue context indexes by application, CV, and assessment.

Migration 0009 will additionally need, at minimum:

- unique stable destination identity within the project;
- active-operation uniqueness on `(integration_key, destination_id,
  application_id)` for non-terminal/non-reconciled work;
- unique logical idempotency keys;
- task-to-application and task-to-destination foreign keys;
- attempt uniqueness by `(task_id, attempt_number)` and stable attempt UUID;
- reconciliation rows linked to both task and original attempt;
- indexes for claimable work, leases, reconciliation-required work, application,
  destination, and idempotency lookup;
- immutable snapshot guards and state-transition constraints.

Those migration-0009 indexes and constraints are requirements, not existing
objects.

## 6. Existing functions, RPC signatures, and conventions

### Foundation and domain RPCs

Migration 0001 supplies the timestamp/helper functions used by later triggers.
Migrations 0003–0006 use guarded `SECURITY DEFINER` functions for operations
such as job publication, application creation, CV replacement/extraction
recording, answer/consent recording, assessment creation/result persistence,
assessment transition, and override creation.

Migration 0007 provides the trusted status/assignment operations:

- `change_application_status(p_application_id uuid, p_new_status text,
  p_changed_by uuid, p_change_reason text, p_withdrawal_reason text default
  null)` returning a result table;
- `assign_application(uuid, uuid, uuid, text)`;
- `system_assign_application(uuid, uuid, text)`;
- internal activity/history validation and insert helpers.

Migration 0008 provides:

- `processing_jobs_retry_delay(integer) returns interval`;
- `processing_jobs_reconcile_entity_terminal(uuid, text, text, text) returns
  text`;
- `processing_jobs_recover_one(uuid) returns text`;
- `enqueue_processing_job(text, uuid, uuid, uuid, integer, integer,
  timestamptz, text)` returning the created/existing queue identity and state;
- `recover_expired_processing_jobs(integer)` returning job/result rows;
- `claim_processing_jobs(text, integer, integer default 300)` returning
  `processing_jobs` rows;
- `renew_processing_job_lease(uuid, text, uuid, integer)` returning lease data;
- `complete_processing_job(uuid, text, uuid) returns processing_jobs`;
- `retry_processing_job(uuid, text, uuid, text, text) returns processing_jobs`;
- `fail_processing_job(uuid, text, uuid, text, text, text) returns
  processing_jobs`.

The worker mutation signatures consistently take the job ID, worker identity,
and claim token. Migration 0009 should use the same explicit inputs and add
lease-expiry validation to every worker mutation, including preparation/start,
completion, retry, permanent failure, uncertain outcome, and lease renewal.

### Function security conventions

The inspected migrations generally use:

- `SECURITY DEFINER` for trusted mutation RPCs;
- `SET search_path = ''` and fully qualified object references;
- explicit `REVOKE ALL` from `PUBLIC`, `anon`, `authenticated`, and
  `service_role` where a function is internal;
- explicit `GRANT EXECUTE` to `service_role` for selected trusted operations.

The exact production function catalog and role grants are **unverified** until
queried from a live database. The repository establishes only what the SQL
migrations declare.

## 7. RLS policies and table/function grants

No `ALTER TABLE ... ENABLE ROW LEVEL SECURITY` or `CREATE POLICY` definitions
were found in migrations 0001–0008. Therefore, the repository verifies **zero
RLS policies** for the existing tables.

The migrations instead revoke table access from the ordinary Supabase roles.
In particular, `profiles`, `agency_settings`, the domain tables, history/audit
tables, assessments, and `processing_jobs` receive restrictive table grants.
Selected trusted RPCs are explicitly executable by `service_role`; internal
helpers are not broadly executable.

This creates a direct migration-0009 design requirement:

1. Decide whether new integration tables follow the existing revoke-and-RPC
   model, use RLS, or use both.
2. Explicitly revoke default function execution from `PUBLIC`, `anon`, and
   `authenticated` for every privileged function.
3. Do not claim a separate worker role exists; none is defined in these files.
4. If `service_role` is used by the application server, enforce the n8n
   worker-only boundary in application-server code. n8n must never receive the
   credential or direct database access.
5. Treat `postgres` as a migration/administrative identity, not an ordinary
   production worker credential.

Whether Supabase’s deployed role configuration grants additional privileges
outside these migration files is **unverified**.

## 8. Existing triggers

Verified trigger patterns include:

- `set_updated_at()` maintenance triggers on mutable domain tables;
- profile and agency-settings timestamp triggers;
- job/version publication and current-version guards;
- published job-version child mutation guards;
- application job-version validation;
- answer and consent relationship validation;
- consent immutability guard;
- assessment update/delete safeguards and override immutability;
- application insert history/assignment/activity creation from migration 0007;
- append-only history/audit guards;
- `processing_jobs` timestamp maintenance trigger.

Migration 0009 should add explicit guards for approved payload and destination
snapshot immutability, integration state combinations, attempt/reconciliation
append-only behavior, and any task-level provider-attempt phase transitions.
It must not attach a generic `set_updated_at` trigger in a way that silently
rewrites immutable snapshot or history fields.

## 9. Compatibility with approved contract v1.7.8

### Compatible foundations

- Supabase remains authoritative.
- `application_id` is already a stable UUID primary key and can be the durable
  logical identity for the Sheets row.
- Existing job versions, CV versions, and assessment records provide the
  source data needed for an approved payload snapshot.
- Migration 0008 provides the established claim-token/lease vocabulary and
  bounded retry model.
- Migration 0007 provides append-only audit structures and the required
  `user`/`system` actor types.
- Existing tables are already protected from direct ordinary-role mutation,
  which is consistent with a trusted application-server boundary.

### New objects required by the contract

The contract requires migration 0009 to introduce, or explicitly provision:

- an integration/destination registry bound to the one-agency project;
- immutable provider destination snapshots at approval;
- `integration_sync_tasks` with request/approval state, approved payload and
  destination snapshots, logical idempotency, claim/lease fencing, retry
  fields, and bounded errors;
- append-only `integration_sync_attempts` with immutable provider outcomes;
- append-only reconciliation history linked to task and provider attempt;
- task-level reconciliation state distinct from immutable provider outcome;
- RPCs for request, atomic Admin approval/enqueue, rejection, worker claim,
  prepare/start, complete, retry, permanent failure, uncertain outcome, lease
  renewal, and Admin reconciliation;
- exact grants and application-server/worker endpoint boundaries;
- hidden `application_id` row matching and cached provider row locator fields.

None of these are present in migrations 0001–0008.

### Discrepancies or risks requiring explicit resolution

1. **Contract status header:** The inspected v1.7.8 file says
   `PROPOSED — NOT YET APPROVED`, while the user instruction says it is
   formally approved. This report does not change the file; the release status
   should be reconciled in project governance.
2. **Agency ownership:** The contract discusses destination ownership, but the
   existing database has one singleton settings row and no agency columns on
   applications. A destination can be project-bound, but a multi-agency
   foreign-key model is not available without a new prerequisite schema.
3. **Authentication timing:** `profiles` exists in 0002, but the approved
   sequence reserves authentication-profile work for 0012. Migration 0009
   must recheck an existing profile’s `role = 'admin'` and `is_active = true`
   for Admin operations without assuming 0012 objects exist.
4. **Worker role:** No separate custom worker database role is declared.
   Migration 0009 must not invent one. The safe currently supported boundary is
   application-server code holding `service_role`, with n8n calling only an
   allowlisted worker endpoint.
5. **RLS:** The contract’s security requirements cannot be described as
   existing RLS enforcement. RLS would be new and must be deliberately
   designed, or the new tables must follow the existing RPC-only grant model.
6. **Processing queue separation:** `processing_jobs` is for CV extraction and
   assessment only. Integration synchronization must not reuse its job types
   or overwrite its terminal/recovery semantics.
7. **Payload mapping:** Existing normalized source fields do not include a
   Google Sheets synchronization snapshot. Migration 0009 must define the
   allowlisted payload fields, canonicalization/hash rules, and any mapping for
   the approved ten visible columns plus hidden `application_id`.
8. **Provider evidence:** The repository contains no Google provider adapter or
   operation-reference implementation. Evidence guarantees for
   `confirmed_applied` and `confirmed_not_applied` are therefore unverified.

## 10. Naming conflicts and integration hazards

No existing table names conflict directly with the proposed integration names
`integration_destinations`, `integration_sync_tasks`,
`integration_sync_attempts`, or reconciliation history. No existing function
name for integration synchronization was found.

Avoid these hazards:

- Do not call an integration task a `processing_job`; the existing queue has
  different job types and constraints.
- Do not reuse `claim_token` or lease columns from `processing_jobs` by foreign
  key. Integration tasks need their own fencing state.
- Do not reuse `provider_attempt_id` as a mutable task-level outcome. Attempt
  history must remain append-only; task fields represent the latest state.
- Do not use a mutable destination key as the active-operation identity when a
  stable destination UUID is available.
- Do not use `agency_settings.singleton_key` as a general tenant ID. If a
  destination references agency settings, use the actual `agency_settings.id`
  primary key and preserve the singleton constraint.
- Do not add a new migration-0007 actor type for n8n; use `system` in the
  existing audit vocabulary.

## 11. Dependencies and assumptions requiring verification

The following are repository- or design-level prerequisites, not verified live
database facts:

1. The deployed database matches migrations 0001–0008 in order and without
   local edits.
2. The deployed `service_role` grants match the explicit grants in the SQL.
3. The application server can expose a narrowly allowlisted worker endpoint
   without exposing its `service_role` credential.
4. A Google adapter can provide destination identity, row matching by hidden
   `application_id`, duplicate detection, idempotent write behavior, and
   reliable operation references where required.
5. Provider configuration fields needed to determine a spreadsheet/tab target
   are known and can be frozen in an approved snapshot.
6. The application server can derive the actor profile UUID from the
   authenticated user before invoking Admin RPCs; the RPC must recheck profile
   role and active state but is not an independent user-authentication layer.
7. Retention and redaction rules exist for payload snapshots, provider error
   summaries, attempt history, and reconciliation evidence.
8. The project’s one-agency boundary is intentional and must remain explicit.

## 12. Recommended migration 0009 implementation order

This is a design recommendation only; no SQL was written or executed.

1. **Freeze prerequisites and naming.** Confirm the one-agency model,
   `agency_settings(id)` reference, destination identity, allowed integrations,
   payload allowlist, and canonical hash/idempotency rules.
2. **Create the destination registry.** Store stable destination IDs and the
   provider configuration needed to identify spreadsheet and tab targets. Bind
   each destination to the project’s agency settings row using the verified
   primary key.
3. **Create synchronization task state.** Add request/approval state, nullable
   operational status for pending/rejected requests, ownership references,
   immutable approved payload/destination snapshots, logical idempotency, lease
   and claim fields, retry/error fields, and timestamps.
4. **Add append-only history.** Create provider-attempt and reconciliation
   history with task/attempt foreign keys, immutable outcome rules, and indexes.
5. **Add state/ownership constraints and triggers.** Enforce pending/rejected
   `status IS NULL` and `active_sync = false`; approved eligible tasks queue;
   snapshot immutability; active-operation uniqueness; uncertain-operation
   retry blocking; and destination/application project ownership.
6. **Add internal helper functions.** Canonicalize payloads, calculate hashes,
   validate state transitions, record audit events, and perform fenced claim or
   attempt bookkeeping with a fixed search path.
7. **Add atomic Admin RPCs.** Implement request, approve/enqueue, reject, and
   reconciliation operations. Approval must validate Admin profile state,
   ownership, snapshots, idempotency, active-operation lock, and queue status in
   one transaction.
8. **Add fenced worker RPCs.** Implement claim, lease renewal, prepare/start,
   complete, retry, permanent failure, and uncertain-outcome operations. Every
   mutation must check task ID, worker identity, matching token, and unexpired
   lease.
9. **Apply exact grants.** Revoke default execution from `PUBLIC`, `anon`, and
   `authenticated`; grant only the intended operations to `service_role` or a
   separately verified role. Do not create an unverified custom role by
   assumption.
10. **Perform static verification before implementation handoff.** Check
    function signatures, constraint/state consistency, foreign-key ownership,
    immutable snapshot guards, append-only history, and migration ordering.

## 13. Readiness and blockers

**Ready for:** detailed migration-0009 design and review against the existing
repository schema.

**Not ready for:** writing or applying migration 0009 until the following are
resolved:

- destination registry ownership and exact provider snapshot fields;
- whether new tables use RLS, RPC-only grants, or both;
- exact `service_role`/application-server endpoint boundary and whether a
  separately provisioned worker role will exist;
- provider evidence guarantees and reconciliation adapter behavior;
- canonical payload allowlist, hash, and idempotency definition;
- durable attempt/reconciliation ordering around worker crashes;
- retention/redaction policy for immutable snapshots and evidence.

These are genuine implementation prerequisites, not failures of the existing
0001–0008 schema.

## 14. Read-only completion statement

The following were inspected: migrations 0001–0008 and the repository copy of
the v1.7.8 n8n Integration Contract. This report is the only new artifact from
this phase.

No migration 0009 was created. No SQL was written or executed. No connection
was made to Supabase. Existing migration files, application code, environment
variables, and earlier contract versions were not modified. Nothing was
staged or committed in Git.
