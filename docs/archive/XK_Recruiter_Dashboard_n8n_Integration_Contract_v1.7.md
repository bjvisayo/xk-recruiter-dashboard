# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7  
**Status:** **PROPOSED --- NOT YET APPROVED**  
**Supersedes:** v1.6 only after explicit approval  
**Related documents:** PRD v1.0, TRD v1.0, System Architecture & Database Schema v1.0, Detailed Implementation Plan v1.0  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## Change notice

This document is a proposed reconciliation of the n8n integration contract
against the SQL actually implemented in migrations 0001--0008 and the latest
architecture decisions. It does not approve migration 0009, the Google Sheets
provider configuration, or any provider credentials.

The existing v1.6 document remains unchanged. This document must not be
treated as an implementation authorization until the unresolved decisions in
section 14 are approved.

## 1. Architectural decisions

- Supabase is the system of record.
- n8n is an integration worker and orchestration layer, not the authoritative
  owner of applications, CVs, jobs, assessments, or recruitment status.
- The original n8n workflow is evidence of existing behavior and must not be
  modified as part of this contract task.
- CV extraction and Gemini assessment use the durable `processing_jobs` queue
  implemented by migration 0008.
- Google Sheets synchronization is a separate workflow from CV screening and
  assessment processing.
- Email dispatch is a separate workflow from both application processing and
  Sheets synchronization.
- AI recommendations never change recruitment status automatically.
- A reassessment creates a new immutable assessment record.
- Google Sheets is a secondary destination. A Sheets outage must never prevent
  saving an application, CV, or assessment in Supabase.

## 2. Implemented database baseline

### 2.1 Migrations 0001--0008

The following statements are based on direct inspection of the SQL files, not
on the previous contract summary:

- Migrations 0001--0006 implement the core domain, CV versions, consent,
  assessments, and human overrides.
- Migration 0007 implements application status history, assignment history,
  append-only activity logs, and trusted status/assignment operations.
- Migration 0008 implements only CV extraction and application-assessment
  processing jobs. Its header explicitly excludes integration sync, email
  tasks, RLS, Storage, authentication, and processing-job activity actions.
- Migrations 0001--0008 define no Google Sheets synchronization table or RPC.
- Migrations 0001--0008 define no RLS policies. They revoke direct table
  privileges and expose selected operations through narrowly scoped RPCs.

### 2.2 Actual `processing_jobs` schema

Migration 0008 implements `public.processing_jobs` with:

- `id uuid` primary key.
- `job_type` restricted to `extract_cv` and `assess_application`.
- `application_id uuid` required and foreign-keyed to `applications`.
- Nullable `cv_version_id` and `assessment_id` composite foreign keys that
  include `application_id`.
- `status` restricted to `queued`, `processing`, `retry_wait`, `completed`,
  `needs_manual_review`, and `failed`.
- `priority`, `attempt_count`, `max_attempts`, and `available_at`.
- `locked_at`, `locked_by`, `lease_expires_at`, and **`claim_token uuid`**.
- Unique `idempotency_key`.
- Bounded `last_error_code` and `last_error_summary`.
- `completed_at`, `created_at`, and `updated_at`.

The lock-shape constraint requires all lease and claim fields while a row is
`processing` and requires them to be NULL for every other status. Attempts are
bounded by `max_attempts`, which is constrained to 1--10.

### 2.3 Actual queue RPCs

Migration 0008 provides the following trusted operations:

- `enqueue_processing_job`
- `recover_expired_processing_jobs`
- `claim_processing_jobs`
- `renew_processing_job_lease`
- `complete_processing_job`
- `retry_processing_job`
- `fail_processing_job`

Claiming uses `FOR UPDATE SKIP LOCKED`. Worker mutations require the job ID,
worker ID, and **claim token**. Expired recovery clears the old ownership and
uses the existing retry/manual-review state model. The contract therefore uses
`claim_token` terminology. `claim_generation` is not an implemented migration
0008 field and must not be described as existing.

All processing-job tables and functions are directly revoked from
`PUBLIC`, `anon`, `authenticated`, and `service_role`; the worker RPCs are
granted to `service_role`.

## 3. Application processing contract

### 3.1 Claim and input retrieval

n8n claims `extract_cv` or `assess_application` jobs through the existing
migration 0008 RPCs. It must not directly update `processing_jobs`.

For a claimed job, n8n retrieves and validates the authoritative:

- application and candidate;
- current or explicitly referenced CV version;
- private Storage object path;
- applied job version;
- published job description;
- job criteria, weights, required flags, and thresholds;
- application answers where relevant; and
- consent/lawful-basis information required for processing.

CV files remain in private Supabase Storage. n8n uses a short-lived signed URL
or an equivalent secured server-side retrieval path. Signed URLs, credentials,
full CV text, and unnecessary PII must not be written to ordinary logs.

### 3.2 CV extraction

The production workflow supports PDF and DOCX files. It validates MIME type,
file size, and extraction usability before assessment.

For scanned PDFs, the workflow uses an OCR fallback. The OCR provider,
limits, timeout, and retention behavior remain provider-level decisions and
must be approved before production deployment.

Extraction failures are persisted through the existing CV/processing-job
boundaries and become visible for human review after retry exhaustion. A
failed extraction must not create a completed assessment.

### 3.3 Gemini assessment

n8n sends Gemini only the minimum evidence required for the selected immutable
job version. Production prompts must not use the exported hardcoded BIM Lead
description.

Gemini output is structured JSON and is rejected when it has malformed JSON,
wrong types, invalid enums, out-of-range scores, unknown criteria, duplicate
criteria, or incomplete required structure.

Provider values are advisory. Server-side calculation remains authoritative.
Missing evidence is represented as missing or insufficient evidence, not as a
zero score or confirmed gap.

### 3.4 Immutable assessments and deterministic calculation

Migration 0006 already implements the relevant assessment fields, including:

- provider and model identifiers;
- prompt and output-schema versions;
- threshold snapshots;
- `evidence_coverage_percent`;
- `evidence_coverage_threshold_percent`;
- `provider_overall_score`;
- `calculated_overall_score`;
- provider and calculated recommendations;
- human-review and disagreement flags;
- disagreement details and calculation version;
- criterion results, strengths, gaps, missing information, and screening
  questions;
- validated provider output and sanitized error fields; and
- lifecycle timestamps and creator attribution.

Migration 0003 already implements
`job_versions.min_evidence_coverage_percent`. Migration 0006 snapshots the
threshold into each assessment. v1.7 therefore treats these fields as
implemented, not proposed amendments.

Migration 0006 also provides guarded result persistence, guarded assessment
transitions, deletion prevention, and separate append-only assessment
overrides. A reassessment inserts a new assessment number and never overwrites
a completed assessment.

AI recommendations remain separate from `applications.status`. Only a human
recruiter may make the recruitment-stage decision.

## 4. Google Sheets synchronization

### 4.1 Workflow separation and authority

Sheets synchronization is not part of the CV extraction or Gemini assessment
worker. It is a separate workflow operating on approved synchronization tasks.

Supabase remains authoritative. The synchronization workflow must not change
the application’s recruitment status, assessment result, or CV state.

### 4.2 Request and approval lifecycle

Recruiters may request synchronization of an application. Only an Admin may
approve or reject that request.

Approval captures an immutable synchronization snapshot. A later change to
the application, candidate, assessment, or approved output requires a new
request and a new Admin approval; it must not mutate the approved snapshot.

To preserve the existing operational task states, the recommended design is a
separate approval state rather than adding approval values to the task status:

- approval state: `pending`, `approved`, or `rejected`;
- operational status: `queued`, `processing`, `synced`, or `failed`.

Only approved tasks may be claimed. A rejected request is never sent to
Google Sheets. The exact request/approval columns are part of the migration
0009 proposal in section 8 and require approval.

### 4.3 Approved payload allowlist

The synchronization snapshot has an explicit top-level JSON allowlist. No
other payload keys are accepted:

```text
name
years of experience
software
sector
score
strength
gaps
recommendation
email
date_added
application_id
```

The first ten fields are the ten approved visible Google Sheets columns. The
eleventh field, `application_id`, is a hidden managed column and is the stable
Supabase row identity.

The payload must be a JSON object with no unknown keys. It must not contain
CV files, full extracted CV text, signed URLs, credentials, provider secrets,
or arbitrary application columns.

The contract does not approve spreadsheet headers beyond the ten listed
visible names and the hidden `application_id` column. The exact canonical JSON
types and normalization rules for `years of experience`, `score`,
`recommendation`, and `date_added` remain unresolved and are listed for
approval in section 14. Until approved, the RPC must reject values that do
not satisfy the approved canonical representation rather than coercing them
silently.

### 4.4 Destination and row identity

There is one configured spreadsheet per agency. An Admin configures the
Google account, spreadsheet, and destination tab through the approved
configuration process. Credentials do not belong in ordinary agency settings
or client-visible configuration.

Every managed destination row contains the hidden stable `application_id`.
Synchronization updates that row instead of appending a duplicate.

Legacy rows without `application_id` are outside automatic processing. They
require a separate verified, unambiguous operator reconciliation process.
Candidate email alone is never a sufficient row-matching key.

The earlier and current Human Review gid values remain unverified. v1.7 does
not approve or hardcode either value.

### 4.5 Success and failure behavior

The task becomes `synced` only after the external provider confirms successful
completion of the update. A timeout or uncertain provider result is not a
successful sync and must not authorize a blind duplicate append.

Temporary failures retry with bounded deterministic backoff. Exhausted or
permanent failures become visible for Admin recovery. Ambiguous legacy-row
matching is failed for reconciliation and is never automatically replaced by
an appended row.

## 5. Separate email workflow

Email dispatch remains separate from application screening and Sheets sync.

The v1.6 approval rules remain in force:

- rejection and outcome communications require recruiter review and explicit
  approval;
- AI recommendations cannot send rejection communications automatically;
- unapproved or cancelled email tasks cannot be claimed;
- a durable dispatch intent must be committed before an external provider
  request;
- logical email identity and dispatch-attempt identity remain distinct;
- uncertain or held attempts block blind resend; and
- confirmed-sent, confirmed-not-sent, and unresolved outcomes require
  different guarded handling.

Email tables and RPCs belong to migration 0010, not migration 0009.

## 6. Reconciliation of v1.6 with implemented SQL

The following v1.6 statements require correction in v1.7:

| v1.6 topic | Implemented SQL | v1.7 correction |
|---|---|---|
| Queue fencing | Migration 0008 has `claim_token uuid` | Use `claim_token`; do not describe `claim_generation` as implemented |
| Queue statuses | Migration 0008 has `queued`, `processing`, `retry_wait`, `completed`, `needs_manual_review`, `failed` | Preserve these exact values |
| Processing queue scope | 0008 supports only `extract_cv` and `assess_application` | Keep Sheets in a separate queue/table |
| Evidence threshold | 0003 has `job_versions.min_evidence_coverage_percent`; 0006 has `assessments.evidence_coverage_threshold_percent` | Treat both as implemented |
| Provider/calculated scores | 0006 has provider and calculated score fields | Do not describe them as pending schema amendments |
| Assessment immutability | 0006 has update/delete guards and separate overrides | Describe as implemented database safeguards |
| Integration sync | No table or RPC exists in 0001--0008 | Define it as migration 0009 scope only |
| RLS | No RLS policies exist in 0001--0008 | Migration 0009 may enable RLS for its table, but must not imply existing tables already have policies |
| Audit actors | 0007 supports `user` and `system`, not `integration` | Do not add integration audit actors or modify 0007 in 0009 |

## 7. Proposed migration 0009 model

Migration 0009 introduces only the dedicated Google Sheets synchronization
model. It does not modify migrations 0001--0008, `processing_jobs`, audit
functions, assessment tables, email tables, authentication, or provider
configuration.

### 7.1 Proposed table

`public.integration_sync_tasks`

Required identity and approval fields:

- `id uuid` primary key;
- `integration_key text NOT NULL`, initially only `google_sheets`;
- `entity_type text NOT NULL`, initially only `application`;
- `entity_id uuid NOT NULL`, referencing `applications(id)` with restrictive
  deletion behavior;
- `requested_by uuid NOT NULL`, referencing `profiles(id)`;
- `requested_at timestamptz NOT NULL`;
- `approval_status text NOT NULL`, initially `pending`, `approved`, or
  `rejected`;
- `approved_by uuid`, referencing `profiles(id)`;
- `approved_at timestamptz`;
- `approval_reason text`, bounded and required for rejection;

Snapshot fields:

- `payload jsonb NOT NULL`;
- `payload_version text NOT NULL`;
- `payload_hash text NOT NULL`;
- `snapshot_created_at timestamptz`;
- `destination_key text NOT NULL`;
- `destination_row_key text`, containing the managed application row identity
  after approval or reconciliation;

Task and fencing fields:

- `status text NOT NULL`, initially `queued`, `processing`, `synced`, or
  `failed`;
- `attempt_count integer NOT NULL DEFAULT 0`;
- `max_attempts integer NOT NULL DEFAULT 3`;
- `next_attempt_at timestamptz`;
- `last_error_code text`;
- `last_error_summary text`;
- `idempotency_key text NOT NULL`;
- `locked_at timestamptz`;
- `locked_by text`;
- `lease_expires_at timestamptz`;
- `claim_token uuid`;
- `synced_at timestamptz`;
- `created_at timestamptz NOT NULL`;
- `updated_at timestamptz NOT NULL`.

The approval fields are intentionally separate from operational status. This
prevents an approval value from being confused with worker processing state.
If the project instead approves an `awaiting_approval` operational state,
that is a schema change requiring explicit approval before migration 0009.

### 7.2 Constraints

The proposed migration must enforce:

- `integration_key = 'google_sheets'`;
- `entity_type = 'application'`;
- the application foreign key and restrictive deletion behavior;
- non-empty bounded integration, destination, payload-version, and idempotency
  values;
- `approval_status IN ('pending', 'approved', 'rejected')`;
- `status IN ('queued', 'processing', 'synced', 'failed')`;
- `max_attempts BETWEEN 1 AND 10`;
- `attempt_count >= 0 AND attempt_count <= max_attempts`;
- `payload` is a JSON object;
- every payload key is in the explicit eleven-key allowlist from section 4.3;
- the payload contains the approved `application_id` matching `entity_id`;
- approval requires `approved_by` and `approved_at`;
- rejection requires a bounded non-empty approval reason;
- approval cannot be changed after the snapshot is created;
- approved tasks have immutable payload, payload version, payload hash, and
  snapshot timestamp;
- `status = 'synced'` requires `synced_at`;
- non-synced states have NULL `synced_at`;
- `status = 'processing'` requires `locked_at`, `locked_by`,
  `lease_expires_at`, and `claim_token`;
- non-processing states clear all lease and claim fields;
- `lease_expires_at > locked_at` when both exist; and
- error codes and summaries are bounded, sanitized, and free of full CV text,
  credentials, signed URLs, and provider secrets.

The exact canonical type checks for individual payload values remain an
approval dependency. The migration must not silently accept arbitrary JSON or
silently coerce unapproved representations.

### 7.3 Idempotency

The idempotency key identifies one specific synchronization operation, not
merely an application. A later approved snapshot for the same application
must be able to use a different idempotency key.

The proposed unique constraint is:

```text
UNIQUE (idempotency_key)
```

The destination row identity is separately unique when present:

```text
UNIQUE (integration_key, destination_key, destination_row_key)
```

This prevents two tasks from owning the same managed destination row while
allowing a new approved snapshot to supersede an earlier synchronization task.

## 8. Proposed migration 0009 RPCs

All functions are narrowly scoped `SECURITY DEFINER` functions with
`SET search_path = ''`, fully qualified object names, explicit validation, and
the privilege pattern used by migration 0008.

### 8.1 `request_integration_sync`

Creates a pending recruiter request with no externally processable approval.
It validates the application, destination identifier, requester, and
idempotency identity. It must not permit a recruiter to create an approved
snapshot or invoke Google Sheets.

### 8.2 `approve_integration_sync`

Validates an Admin actor and pending request, creates the immutable allowlisted
payload snapshot, computes and stores the payload hash, records approval
identity/time, and makes the task eligible for queueing. It must reject a
second approval or any mutation of an approved snapshot.

### 8.3 `reject_integration_sync`

Validates an Admin actor, records a bounded reason, and prevents the request
from being claimed or sent.

### 8.4 `enqueue_integration_sync_task`

Creates or returns the already-existing approved task by its operation-specific
idempotency key. It must not enqueue an unapproved request and must preserve
the snapshot hash and payload version.

### 8.5 `claim_integration_sync_tasks`

Uses `FOR UPDATE SKIP LOCKED` to claim only approved, eligible tasks. It sets
`processing`, increments `attempt_count`, creates a fresh `claim_token`, and
sets worker and lease fields atomically.

### 8.6 `recover_expired_integration_sync_tasks`

Finds only `processing` rows whose lease has expired according to
`pg_catalog.clock_timestamp()`. It clears the stale ownership. Tasks with
attempts remaining return to `queued` with deterministic backoff; exhausted
tasks become `failed`. Recovery must prevent the expired worker from applying
any later state change.

### 8.7 `renew_integration_sync_task_lease`

Requires task ID, worker ID, matching claim token, processing status, and an
unexpired current lease. It must reject stale or superseded workers.

### 8.8 `complete_integration_sync_task`

Requires the current task ID, worker ID, and claim token. It records the
verified destination row key and marks the task `synced` only after n8n has
confirmed the external update. It must reject completion by stale workers and
must not accept an uncertain provider outcome as success.

### 8.9 `retry_integration_sync_task`

Requires current ownership and claim token, stores sanitized error data, and
returns a temporary failure to `queued` with bounded deterministic backoff.
It must not retry an unapproved, rejected, or snapshot-mutated task.

### 8.10 `fail_integration_sync_task`

Requires current ownership and claim token and marks permanent, exhausted, or
ambiguous-reconciliation failures as `failed`. It must preserve the approved
snapshot and never append a replacement spreadsheet row.

The final function signatures, including whether request/approval operations
are combined with enqueue, require approval before migration implementation.

## 9. Indexes

Migration 0009 should create indexes for:

- unique `idempotency_key`;
- unique non-NULL `(integration_key, destination_key,
  destination_row_key)`;
- eligible approved tasks by `status`, `approval_status`,
  `next_attempt_at`, `created_at`, and `id`;
- expired processing leases by `lease_expires_at` and `id`;
- application history by `entity_id` and `created_at DESC`;
- destination lookup by `integration_key`, `destination_key`, and
  `destination_row_key`;
- approval administration by `approval_status`, `requested_at`, and `id`.

The migration should not duplicate indexes already created by migrations
0001--0008 or add indexes for unapproved query patterns.

## 10. RLS and privileges

Migration 0009 should enable RLS on `public.integration_sync_tasks`.

It should revoke direct table privileges from `PUBLIC`, `anon`,
`authenticated`, and `service_role`, matching migration 0008. It should grant
only the required worker and controlled request/approval RPC execution to the
appropriate roles:

- `service_role` and `postgres` for worker queue operations;
- the final authenticated request/approval grants only after the authentication
  and role model is approved in the migration sequence;
- no Admin dashboard read policy in migration 0009.

Migration 0009 must not modify migration 0007 audit actor types, action
whitelists, or audit functions. Integration activity logging requires a future
approved audit extension or a separately approved system-actor path.

## 11. Security and data minimization

- Use fully qualified names and an empty function search path.
- Never expose direct table writes to n8n or clients.
- Validate requester and Admin roles server-side.
- Do not log CV contents, full extracted text, signed URLs, credentials, or
  unnecessary candidate data.
- Keep candidate email only because it is an explicitly approved Sheets
  column; do not use it as the row identity.
- Hash the exact approved snapshot representation, not a reconstructed or
  provider-mutated payload.
- Preserve the original approved snapshot when an external update fails.
- Treat uncertain Google API outcomes as reconciliation failures, not as
  permission to append a new row.

## 12. Implementation sequence

The approved migration order remains unchanged:

1. 0007 --- history and audit
2. 0008 --- processing jobs
3. 0009 --- integration sync
4. 0010 --- email tasks
5. 0011 --- indexes and validation
6. 0012 --- authentication profiles

Migration 0009 must not modify existing migrations or absorb email, audit,
authentication, or generic validation responsibilities assigned to later
migrations.

## 13. Acceptance criteria

### Application processing

- n8n claims through the existing 0008 RPCs using `claim_token`.
- Concurrent claims are exclusive.
- Expired leases are recovered safely.
- A stale worker cannot renew, complete, retry, or fail a superseded job.
- PDF and DOCX extraction works through private Storage access.
- Scanned PDF OCR fallback is handled explicitly.
- Extraction failures become visible for human review.
- Gemini output is schema-validated before persistence.
- Assessment scores and recommendations are calculated and persisted without
  changing recruitment status.
- Reassessment creates a new immutable assessment.

### Sheets synchronization

- Synchronization is separate from AI screening.
- A recruiter request cannot be sent before Admin approval.
- Approval creates an immutable payload snapshot and hash.
- A later application change requires a new approval.
- Payload keys are restricted to the ten approved visible fields plus hidden
  `application_id`.
- Managed rows use `application_id` and are updated rather than duplicated.
- Candidate email is retained but never used alone for matching.
- Legacy ambiguous rows do not enter automatic processing.
- External success is confirmed before a task becomes `synced`.
- Temporary failures retry with bounded backoff.
- Exhausted and uncertain failures remain recoverable by Admins.

### Email

- Email dispatch remains separate from screening and Sheets.
- Rejection and outcome communications require approval.
- Dispatch intent is committed before an external request.
- Uncertain outcomes prevent blind resend.

## 14. Unresolved decisions requiring approval

Before implementing migration 0009, approve:

1. Whether recruiter request and Admin approval fields belong directly on
   `integration_sync_tasks` as proposed, or in a separate request table.
2. Whether operational status remains exactly `queued`, `processing`,
   `synced`, and `failed` with a separate approval status, as recommended.
3. Canonical JSON types and normalization for all ten visible fields,
   especially `years of experience`, `score`, `recommendation`, and
   `date_added`.
4. The exact `payload_version` value and hash algorithm/encoding.
5. Whether `destination_row_key` is the application UUID string or a provider
   row identifier in addition to the hidden `application_id`.
6. The configured destination-key vocabulary for the agency’s tabs. Spreadsheet
   IDs, live headers, and the Human Review gid remain unverified.
7. The exact Admin authorization path before migration 0012 authentication
   profiles are implemented.
8. Whether `postgres` should receive the same RPC grants as `service_role` in
   the deployed Supabase environment.
9. The OCR provider, timeout, size limits, and retention behavior.
10. The final deterministic retry delays and whether a fixed `max_attempts`
    column or a shared retry policy is authoritative.
11. Whether integration events will receive audit coverage in a later approved
    migration, since migration 0007 currently supports only `user` and
    `system` actors.

## 15. Status and guardrails

This is **PROPOSED --- NOT YET APPROVED**.

Do not create migration 0009, modify v1.6, modify migrations 0001--0008,
execute SQL, connect to Supabase, modify provider configuration, stage files,
or commit changes based solely on this document.

