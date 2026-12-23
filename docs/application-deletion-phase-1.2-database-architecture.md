# XK Recruiter Dashboard — Phase 1.2 Database Architecture

## 1. Purpose and design boundary

This document defines the implementation-ready database architecture for application-only deletion. It translates the approved product policy and the Phase 1/1.1 retention decisions into a coherent future schema, lifecycle, RPC, permission, execution, migration, and testing design.

This is a design-only document. It does not create or modify migrations, tables, indexes, functions, triggers, application code, tests, or production data. SQL-like fragments are illustrative only and are not approved for execution.

### Evidence labels

- **VERIFIED** — directly present in the repository.
- **INFERRED** — derived from verified behavior or dependencies.
- **UNVERIFIED** — requires production, provider, deployment, or legal evidence.
- **RECOMMENDATION** — proposed implementation treatment.
- **DESIGN DECISION** — the architecture selected for a future reviewed implementation.

## 2. Repository baseline and evidence

The pre-existing working-tree state is:

```text
 M src/server/applications/actions.ts
?? docs/application-deletion-phase-1-retention-matrix.md
?? docs/application-deletion-technical-design-review.md
?? supabase/migrations/0018_application_deletion_workflow.sql
```

The target document was absent. All listed artifacts were preserved. Migrations `0001`–`0018` were not modified or applied.

The untracked `supabase/migrations/0018_application_deletion_workflow.sql` is an unapproved draft, not a trusted baseline. It contains useful concepts but does not satisfy this design: it does not release the candidate/job uniqueness pair after final deletion, lacks complete rejected-admin attribution, does not provide robust failed/uncertain recovery, does not make audit tables append-only, and does not define complete minimisation for assessments, history, consent, email, or integrations.

Relevant verified sources include:

- `0004_candidates_and_applications.sql`: candidates, applications, `applications_candidate_job_key`, `create_application`, application validation.
- `0005_cv_answers_and_consent.sql`: CV versions, answers, consent, consent validation and immutability.
- `0006_assessments_and_overrides.sql`, `0013`, `0016`, `0017`: assessments, overrides, guards, idempotency, and legacy RPC removal.
- `0007_history_and_audit.sql`: status history, assignment history, activity logs, audit helpers and immutability.
- `0008_processing_jobs.sql`: processing queue, leases, recovery, claim and terminal RPCs.
- `0009_integration_sync.sql`: destinations, sync tasks, attempts, reconciliations, snapshots and provider reconciliation.
- `0010_email_tasks.sql`: email tasks, dispatch intents, leases and uncertain-outcome reconciliation.
- `0012` and `0015`: dashboard list/detail/metrics read RPCs.
- `src/lib/auth/server.ts`, `src/lib/supabase/privileged-server.ts`, application server actions/queries/assignment, dashboard routes, and integration server code.

## 3. Established policy and architecture decisions

The following are treated as approved product requirements:

- Deletion applies to one application, never the shared candidate profile.
- A new legitimate application for the same candidate/job is allowed only after the prior application reaches final `deleted` state.
- Only one application not in final `deleted` state may occupy a candidate/job pair.
- Requesting deletion, approving it, and executing it are separate operations.
- Active recruiters may request assigned applications; active admins may request any application.
- Only an active admin other than the requester may approve or reject.
- Requesters may cancel their own pending requests; admins may cancel pending requests with a reason.
- Approved or executing requests cannot be ordinarily cancelled.
- Execution is trusted server-side, idempotent, recoverable, and blocked by unresolved external operations.
- The application UUID remains an anonymised tombstone identity.
- Ordinary recruiter/application routes exclude deleted applications; authorised admins receive a dedicated deletion-history projection.
- Restrictive foreign keys and append-only protections are preserved rather than weakened.

## 4. Application lifecycle and candidate/job uniqueness

### 4.1 Current schema

**VERIFIED:** `0004_candidates_and_applications.sql` defines:

```text
CONSTRAINT applications_candidate_job_key UNIQUE (candidate_id, job_id)
```

`public.create_application(...)` is the main repository application-creation RPC. It resolves or creates a candidate using normalized email and inserts an application. The unique constraint is the final duplicate safeguard.

Current status values are recruitment statuses (`new`, `screening`, `shortlisted`, `interview_scheduled`, `interviewed`, `hired`, `rejected`, `on_hold`, `withdrawn`). Neither the table check nor `src/lib/applications/types.ts` contains a deletion status.

### 4.2 Design decision: separate lifecycle marker

**DESIGN DECISION A-001:** add a non-null application deletion lifecycle column separate from recruitment `status`.

Proposed application lifecycle values:

```text
active
deletion_pending
deletion_approved
deletion_in_progress
deletion_blocked
deleted
```

The lifecycle column should have a valid default of `active`, a check constraint over exactly the approved values, and a consistency check for `deleted_at` and `deleted_by_request_id`:

- non-deleted state: `deleted_at IS NULL`, `deleted_by_request_id IS NULL`;
- `deleted`: both are non-null.

Recruitment `status` remains unchanged. A deletion lifecycle is a privacy/operational state, not a recruiting stage.

### 4.3 Design decision: active-only unique index

**DESIGN DECISION A-002:** replace the current global uniqueness rule with an active-only partial unique index whose predicate keeps the candidate/job pair occupied until final deletion.

Illustrative only, not executable:

```sql
-- Illustrative design; not approved SQL.
CREATE UNIQUE INDEX applications_not_deleted_candidate_job_uq
  ON public.applications (candidate_id, job_id)
  WHERE deletion_state <> 'deleted';
```

This predicate is intentionally not `deletion_state = 'active'`. Pending, approved, in-progress, blocked, and failed deletion states continue to occupy the pair. Reapplication becomes possible only after final `deleted` state.

The existing `applications_candidate_job_key` normal unique constraint must be removed or replaced in a reviewed migration; it cannot coexist with multiple deleted tombstones for the same pair.

### 4.4 Consequences and compatibility

| Concern | Design outcome |
|---|---|
| Active duplicates | Prevented by the partial unique index and application creation RPC. |
| Pending/approved/blocked/failed deletion | Still blocks a new application; no race window before final deletion. |
| Completed deletion | Releases the candidate/job pair for a new active application. |
| Multiple historical tombstones | Allowed; each retains a distinct application UUID and tombstone reference. |
| Resurrecting a deleted application | Forbidden. A new application row is created through `create_application`; the old UUID is never reused. |
| Application reference | Retain the original only if approved as non-sensitive; otherwise assign a stable non-sensitive tombstone reference at finalisation. It must remain unique. |
| `create_application` | Must not return or mutate a deleted row. It should insert a new row and let the active-only index enforce concurrent duplicate prevention. |
| Reporting | Ordinary reports filter `deletion_state <> 'deleted'`; deletion history explicitly queries tombstones. |
| Historical joins | Retained evidence can still reference the old UUID; ordinary application reads must not expose it. |

### 4.5 Migration preflight and race protection

Before changing the constraint, the implementation migration must:

1. Confirm whether any deployment has already applied an `0018` variant. Git state alone cannot establish this.
2. Inspect all `applications` rows for duplicate `(candidate_id, job_id)` pairs and classify them by lifecycle/status.
3. Resolve duplicates before creating the partial index; the migration must fail closed if unresolved duplicates remain.
4. Add the non-null lifecycle marker and default before replacing uniqueness.
5. Create the replacement index only after the data preflight passes.
6. Update `create_application` and any candidate lookup logic in the same compatibility window.
7. Use row locking and the database unique index as the final race protection; application-side “check then insert” is insufficient.
8. Test concurrent creates, finalisation versus create, and retries after a failed request.

Rollback should be forward recovery, not a blind restoration of the global unique constraint. If multiple deleted tombstones have been created, reverting to a global constraint is not safe without a data migration that would destroy the approved reapplication behavior.

## 5. Request lifecycle

### 5.1 Request states

Request state is separate from application deletion state:

```text
pending
approved
rejected
cancelled
executing
blocked
failed
completed
```

| State | Meaning | Incoming transitions | Outgoing transitions | Actor/evidence | Visible / work / uniqueness / retry / reversal |
|---|---|---|---|---|---|
| `pending` | Request recorded and awaiting independent admin decision. | New request. | `approved`, `rejected`, `cancelled`. | Active recruiter/admin requester; non-empty reason and idempotency key. | Application remains normally visible; work permitted; pair occupied; can cancel; reversible by decision only. |
| `approved` | Independent admin approved; no destructive work has occurred. | `pending`. | `executing` or `blocked`; no ordinary cancellation. A separate audited abandonment/recovery operation may restore the application only before destructive work starts. | Different active admin, decision timestamp/reason. | Application is visible only in the dedicated admin deletion context; ordinary application reads and mutations are blocked; pair occupied; claimable. |
| `rejected` | Admin declined request. | `pending`. | None for this request. | Different active admin, rejection reason/time. | Application returns to normal operation; visible; all work permitted; pair occupied by active application. |
| `cancelled` | Pending request cancelled. | `pending`. | None for this request. | Requester or active admin, cancellation reason/time. | Application returns to normal operation; visible; all work permitted; pair occupied. |
| `executing` | Trusted executor holds the request lease and is running stages. | `approved`, `blocked`, `failed` after valid retry. | `blocked`, `failed`, `completed`. | Trusted executor, unique execution key, lease and attempt record. | Application is hidden from ordinary views once its lifecycle is in-progress; new work rejected; pair occupied; retry only through recovery. |
| `blocked` | Required processing, provider, Storage, or policy evidence is unresolved. | `approved`, `executing`, `failed`. | `executing`, `failed`; no ordinary cancel. | Sanitized blocker code and stage evidence. | Hidden if lifecycle guard is active; new work rejected; pair occupied; retry after reconciliation. |
| `failed` | Known recoverable execution failure recorded on the request. | `executing` or `blocked`. | `executing` after reconciliation/retry, or `blocked` while unresolved; never ordinary cancellation or implicit restoration. | Bounded error code/summary, attempt, and reconciliation evidence. | Application lifecycle is `deletion_blocked`; hidden; new work rejected; pair occupied; retry allowed only by trusted executor. |
| `completed` | Required cleanup and final tombstone commit completed. | `executing` only after all required stages succeed. | None; idempotent reads return completed. | Completion timestamp, categories, stage evidence. | Deleted application hidden; no new work; pair released by application lifecycle predicate; not reversible/resurrectable. |

### 5.2 Application lifecycle transitions

| Application state | Meaning | Allowed transitions | Visibility and work | Candidate/job uniqueness |
|---|---|---|---|---|
| `active` | Normal application. | `deletion_pending` after request; otherwise normal recruiting transitions. | Visible to authorised application users; normal work permitted. | Occupied. |
| `deletion_pending` | A pending deletion request exists. | Back to `active` on rejection/cancellation; to `deletion_approved` on approval. | Visible to ordinary authorised users; ordinary application mutations and processing remain allowed. A new deletion request is blocked by open-request uniqueness. | Occupied. |
| `deletion_approved` | Independent approval recorded; executor has not claimed. | `deletion_in_progress` on claim; `deletion_blocked` if preflight blocks; `active` only through audited abandonment before destructive work. | Admin deletion context only; ordinary reads and mutations blocked. | Occupied. |
| `deletion_in_progress` | Destructive stages are running. | `deletion_blocked`, `deleted`; `deletion_pending` is not allowed. | Hidden from ordinary lists/routes; all application work rejected. | Occupied. |
| `deletion_blocked` | Application cannot safely proceed. | `deletion_in_progress` after blocker resolution; `active` only if the request is formally abandoned by an authorised recovery decision before destructive work; never silently. | Hidden from ordinary views; all application work rejected. | Occupied. |
| `deleted` | Final anonymised tombstone. | None. | Hidden from ordinary views; only deletion-history projection may expose minimal evidence to admins. | Released for a new active application. |

Rejection and pending cancellation restore the application to `active` in one transaction only while the request is `pending`. Approval does not itself delete data, but it changes the application to an admin-only deletion context and blocks ordinary mutation. A failed execution maps the request to `failed` and the application to `deletion_blocked`; it never silently restores ordinary access. A blocked or failed request resumes only after the recorded blocker/error has confirmed reconciliation, a trusted executor creates a new attempt, and both request and application are locked. Finalisation changes the application to `deleted` only after all mandatory stages have independently confirmed outcomes.

### 5.3 State diagram

```mermaid
stateDiagram-v2
    [*] --> active
    active --> deletion_pending: request
    deletion_pending --> active: reject or cancel
    deletion_pending --> deletion_approved: approve
    deletion_approved --> deletion_in_progress: claim/preflight
    deletion_approved --> deletion_blocked: blocker
    deletion_in_progress --> deletion_blocked: unresolved stage
    deletion_in_progress --> deletion_blocked: recoverable failure
    deletion_blocked --> deletion_in_progress: reconcile and retry
    deletion_in_progress --> deleted: all stages confirmed
    deleted --> [*]
```

## 6. Proposed database schema

This section defines the future design; it is not a migration.

### 6.1 Application lifecycle columns

Add to `public.applications` in a reviewed future migration:

| Column | Type/shape | Purpose |
|---|---|---|
| `deletion_state` | non-null text with default `active` and allow-list | Separates privacy lifecycle from recruiting `status`. |
| `deleted_at` | nullable `timestamptz` | Set only in `deleted`. |
| `deleted_by_request_id` | nullable UUID FK to deletion request, added after the request table exists | Links final tombstone to its completed request. `ON DELETE RESTRICT`; see circular-FK ordering below. |
| optional `deletion_generation` | non-null integer or UUID generation | Fences stale processing/integration/email workers. The exact shape requires worker compatibility review. |

The final tombstone should clear or replace candidate/application fields only after dependency policy is settled. `candidate_id`, `job_id`, and applied version references must not be removed merely to make deletion convenient; child FKs and audit semantics require a deliberate design.

### 6.2 `application_deletion_requests`

One row per user request. Proposed fields:

| Field | Design |
|---|---|
| `id` | UUID primary key; stable request ID. |
| `application_id` | UUID `NOT NULL`, FK to `applications(id)` `ON DELETE RESTRICT`. |
| `requester_profile_id` | UUID `NOT NULL`, FK to `profiles(id)` `ON DELETE RESTRICT`. |
| `request_idempotency_key` | `NOT NULL` bounded text/UUID with unique constraint. Scope may be global or requester-scoped; global is simpler for replay safety. |
| `reason` | `NOT NULL` bounded text with non-whitespace check. |
| `state` | non-null allow-listed request state, default `pending`. |
| `decided_by` | nullable UUID FK to `profiles`; populated for both approve and reject. |
| `decided_at` | nullable timestamp; required when `decided_by` exists. |
| `decision` | nullable allow-list (`approved`, `rejected`); distinct from state if needed for audit shape. |
| `decision_reason` | bounded text; rejection reason required; approval reason optional or required by product policy. |
| `cancelled_by`, `cancelled_at`, `cancellation_reason` | nullable actor/time/reason with shape check; only pending requests may populate them. |
| `execution_id` | nullable UUID FK to an execution parent, `ON DELETE RESTRICT`, if parent-ledger model is selected. |
| `created_at`, `updated_at` | non-null timestamps with controlled update trigger. |
| `completed_at` | nullable timestamp required only for completed. |

Constraints:

- At most one open request for an application in exactly `pending`, `approved`, `executing`, `blocked`, or `failed` states. Rejected, cancelled, and completed requests do not occupy the open-request slot.
- Request idempotency replay returns the original row only when application/requester/key and semantic inputs match.
- Rejected requests must retain `decided_by`/`decided_at` even though no approval fields are populated.
- `requester_profile_id` and `decided_by` may be equal in data, but the decision RPC rejects self-approval.

### 6.3 Durable execution ledger

**DESIGN DECISION D-002:** use a parent execution record plus immutable stage-attempt events. A stage is never updated from `started` to `succeeded`; each lifecycle fact is a new event.

#### Parent: `application_deletion_executions`

Proposed fields:

| Field | Purpose |
|---|---|
| `id` | Execution UUID; referenced by request and attempts. |
| `request_id` / `application_id` | Restrictive FKs to request/application; application ID is retained for correlation only. |
| `execution_key` | Unique idempotency key for a claimed execution. |
| `state` | `claimed`, `blocked`, `failed`, `completed`, or equivalent execution summary. It is a controlled projection of immutable events, not the sole history. |
| `claim_token` | UUID fencing token; never exposed to clients/audit output. |
| `worker_identity` | Bounded trusted executor identity, not a credential. |
| `lease_expires_at` | Recovery boundary. |
| `attempt_count` | Bounded retry count. |
| `last_blocker_code`, `last_error_code`, `last_error_summary` | Sanitized bounded diagnostics. |
| `started_at`, `completed_at`, `created_at`, `updated_at` | Lifecycle timestamps. |

Parent records are mutable only through controlled RPCs. Historical events are never updated or deleted.

#### Child: `application_deletion_execution_events`

Proposed fields:

| Field | Purpose |
|---|---|
| `id` | Append-only event UUID. |
| `execution_id`, `request_id`, `application_id` | Restrictive FKs and correlation. |
| `attempt_number` | Monotonic per execution; a retry creates a new attempt number. |
| `stage_name` | Allow-list such as `claim`, `block_new_work`, `cancel_processing`, `reconcile_processing`, `reconcile_email`, `reconcile_integration`, `verify_storage`, `delete_storage`, `minimise_data`, `finalise_tombstone`. |
| `event_type` | `attempt_created`, `stage_started`, `stage_succeeded`, `stage_blocked`, `stage_failed`, `stage_uncertain`, `stage_reconciled`, or `attempt_completed`. |
| `event_sequence` | Monotonic per execution, allocated under the execution lock. |
| `stage_status` | Optional validated projection of the event (`started`, `blocked`, `succeeded`, `failed`, `uncertain`, `reconciled`). The immutable event type is authoritative. |
| `event_idempotency_key` | Unique for the execution/event semantic payload; same-key exact replay returns the original event. |
| `claim_token`, `worker_identity` | Fencing and trusted execution evidence. |
| `provider_reference` | Bounded external reference only where necessary; no full payload. |
| `outcome_code`, `error_code`, `error_summary` | Allow-listed/bounded sanitized evidence. |
| `removed_categories` | JSON array of allow-listed category codes, not arbitrary data. |
| `started_at`, `completed_at`, `created_at` | Immutable event timestamps. |

The event table must reject updates/deletes through a database trigger, not merely revoked grants. A correction or reconciliation is a new event. The current stage outcome is derived by selecting the latest event for `(execution_id, stage_name, attempt_number)` ordered by `event_sequence`; a retry uses a new attempt number and does not overwrite the prior outcome. A unique `(execution_id, event_idempotency_key)` and locked sequence allocation prevent duplicate events while permitting legitimate retries. Parent summaries must be checked against this immutable event projection by controlled RPCs; a caller cannot directly assert `completed`.

### 6.4 Minimal deletion audit

**DESIGN DECISION B-006:** use the request plus execution ledger as the authoritative deletion evidence, with a separate append-only `application_deletion_audit` event table only if a compact admin/security timeline is needed.

The audit event table is useful for a stable view and should contain only:

- event ID, request ID, application tombstone ID;
- event type (`requested`, `approved`, `rejected`, `cancelled`, `execution_started`, `blocked`, `stage_failed`, `reconciled`, `completed`);
- actor profile ID for user events, system actor type for executor events;
- decision/outcome codes;
- bounded reason only where required;
- allow-listed removed-category codes;
- timestamp.

It must not copy candidate names/emails, CV text, extracted text, signed URLs, credentials, access tokens, raw provider payloads, or unbounded exception messages. It needs:

- restrictive FKs to request/application/profile;
- an append-only trigger rejecting update/delete;
- all table grants revoked from normal roles;
- a dedicated admin read RPC that redacts fields according to role;
- an allow-list/check for event and category values.

### 6.5 Foreign keys, deletion behavior, and indexes

All proposed deletion tables use `ON DELETE RESTRICT` for application, request, execution, and staff references. No cascading deletion is introduced.

Recommended indexes:

- `applications(deletion_state, created_at, id)` or a partial active index for ordinary lists.
- partial unique active/non-deleted candidate/job index.
- deletion requests by `(state, created_at, id)`.
- one-open-request partial unique index on `application_id`.
- executions by `(state, lease_expires_at, id)`.
- stage records by `(execution_id, attempt_number, stage_name)`.
- audit by `(request_id, created_at, id)`.

Indexes must support ordinary list filtering and admin history without making tombstones visible to recruiters.

### 6.6 Circular foreign-key creation order

`applications.deleted_by_request_id` and `application_deletion_requests.application_id` cannot both be declared in the same `CREATE TABLE` order when each target does not yet exist. The safe future migration order is:

1. Add the application lifecycle columns/checks without `deleted_by_request_id`, or add the nullable column without its FK.
2. Create `application_deletion_requests` with `application_id → applications.id ON DELETE RESTRICT` and all request constraints/indexes.
3. Create the execution and audit tables, whose request/application FKs also use `RESTRICT`.
4. Add the `applications.deleted_by_request_id → application_deletion_requests.id ON DELETE RESTRICT` constraint after the request table exists.
5. Backfill/validate only approved completed tombstones, then enable the finalisation consistency check.

Finalisation must lock both rows, verify `request.application_id = application.id`, verify the request is the same request that owns the execution, set `deleted_by_request_id` and request `completed` fields in one transaction, and never delete either parent. A request cannot be deleted while the tombstone references it, and an application cannot be deleted because all application FKs remain restrictive.

### 6.7 Open-request uniqueness

The future request table needs a partial unique index on `application_id` covering exactly:

```text
pending, approved, executing, blocked, failed
```

Illustrative only, not executable:

```sql
-- Illustrative design; not approved SQL.
CREATE UNIQUE INDEX application_deletion_open_request_uq
  ON public.application_deletion_requests (application_id)
  WHERE state IN ('pending', 'approved', 'executing', 'blocked', 'failed');
```

Request creation locks the application and attempts the insert; the index is the final concurrency guard. Rejection, pending cancellation, and completion move the request out of the predicate and release the slot. Retry does not create a request; it creates a new execution attempt for the same open request. A failed request remains open and continues to block reapplication and duplicate deletion requests.

## 7. Immutable-record and assessment minimisation architecture

| Category | Proposed treatment | Remaining operation / protection |
|---|---|---|
| `consent_records` | `VERIFY_BEFORE_DECISION`; then `RETAIN_MINIMAL_AUDIT` or a reviewed restricted representation. | Existing immutability trigger and restrictive FKs remain. Any minimisation requires a narrowly authorised operation, field allow-list, precondition, audit event, and legal approval. |
| `assessment_overrides` | `RETAIN_MINIMAL_AUDIT` for decision/actor/time where justified; review free-text reason. | Do not disable `assessment_overrides_prevent_change`; use a reviewed projection or dedicated minimisation mechanism if required. |
| `application_status_history` | `RETAIN_MINIMAL_AUDIT`; hide from ordinary deleted-application reads. | Existing history protection remains. Free-text/identity treatment is legal-dependent. |
| `assignment_history` | `RETAIN_MINIMAL_AUDIT` or `REDACT` only through approved mechanism. | Restrictive profile/application FKs and history guard remain. |
| `activity_logs` | `RETAIN_MINIMAL_AUDIT` for deletion/security evidence; future deletion events use allow-listed metadata. | Existing append-only protection remains. Historical metadata may need separate review; access restriction is not erasure. |
| Assessment raw/narrative JSON | `DELETE` or `REDACT` candidate-derived content; provenance may be `RETAIN_RESTRICTED`. | Assessment guards and CV/assessment FKs require dependency ordering. |
| Processing error/payload content | `REDACT` or `DELETE` candidate-derived/error text; retain bounded codes. | Worker behavior must be verified; no current payload sanitisation guarantee. |
| Email tasks/intents | `CANCEL` unsent work; `REDACT` unnecessary payload/recipient data after terminal outcome; `RECONCILE` uncertain outcomes. | Sent provider delivery cannot be recalled; retain minimal delivery evidence. |
| Integration snapshots/attempts | `RECONCILE`; then `RETAIN_MINIMAL_AUDIT` sanitized evidence. | Approved snapshots/history are protected; external delete capability is unverified. |

### 7.1 Controlled minimisation operation

If legal/compliance approval requires changing an otherwise immutable record, the future design must use a dedicated `SECURITY DEFINER` operation, not disable a trigger or grant direct table access. It must:

1. Require a trusted executor identity and validate the active service role/operation key.
2. Lock the target record and application/request in a deterministic order.
3. Check the application is in `deletion_in_progress` and the execution lease is valid.
4. Allow only named fields and deterministic redactions; reject arbitrary JSON or user-supplied replacements.
5. Preserve structural and FK-valid values.
6. Append a minimisation event containing only category codes and outcome.
7. Be idempotent for the same execution/stage key.
8. Fail closed if a record cannot be safely minimised.

**UNRESOLVED:** whether any existing immutable records may legally be changed. Retaining a restricted immutable row is the safer default until that decision is approved.

## 8. RPC and permission architecture

All future `SECURITY DEFINER` functions must use `SET search_path = ''`, fully qualified objects, bounded inputs, explicit role/active-profile validation, and explicit grants. Execute privileges are revoked from `PUBLIC`, `anon`, and `authenticated` unless a narrowly scoped authenticated caller is intentionally supported. Browser/server-action role checks are additional defense, not the authority.

| RPC | Purpose and inputs | Authorization / preconditions | Changes / idempotency / locking |
|---|---|---|---|
| `request_application_deletion` | Application ID, requester actor, reason, request idempotency key. | Active recruiter assigned to application or active admin; application lifecycle `active`; reason valid. | Lock application; insert/replay pending request; move application to `deletion_pending`; append request audit. Same key + same semantics returns existing request; mismatch fails. |
| `approve_application_deletion` | Request ID, admin actor, decision reason if policy requires. | Active admin; request `pending`; actor differs from requester. | Lock requester and request; record `decided_by`/`decided_at`/approval; move request `approved`, application `deletion_approved`; no destructive work. Concurrent decision returns one winner. |
| `reject_application_deletion` | Request ID, admin actor, mandatory rejection reason. | Active admin; request `pending`; actor differs from requester. | Lock request/application; record rejector and decision time; request `rejected`, application back to `active`; append event. Idempotent terminal replay may return rejected. |
| `cancel_application_deletion` | Request ID, actor, mandatory reason. | Active requester for own request or active admin; request `pending` only. | Lock request/application; request `cancelled`, application `active`; append event. Approved/executing cancellation fails. |
| `claim_application_deletion` | Request ID or bounded batch, trusted worker ID, execution key, lease duration. | Service-role/trusted executor; request approved/blocked/failed retryable; application state compatible; no competing lease. | Lock request/application; create/reuse execution; set application `deletion_in_progress`; fencing token/lease; append stage. Duplicate key returns existing claim. |
| `record_deletion_stage_outcome` | Execution ID, claim token, stage key, stage result, bounded code/categories/provider reference. | Trusted executor; valid unexpired claim; stage order and application state valid. | Append immutable stage outcome; update parent summary only through controlled RPC. Unknown result becomes `uncertain`/`blocked`, never success. |
| `mark_deletion_blocked` | Execution/claim, blocker code, sanitized evidence. | Trusted executor; valid claim. | Append blocked stage; request/application become blocked; preserves pair and retryability. |
| `retry_application_deletion` | Request/execution ID, trusted executor, new execution key, reconciliation evidence. | Request blocked/failed; prior blockers resolved; no active lease. | Lock, create new attempt, retain prior evidence, set in-progress. No overwrite of prior attempts. |
| `reconcile_deletion_external_outcome` | Stage ID, provider reference/evidence type, bounded outcome, actor. | Trusted adapter or authorised admin for manual reconciliation; outcome allow-listed. | Append reconciliation record; unlock retry only for confirmed safe outcomes; unresolved remains blocked. |
| `finalize_application_deletion` | Execution ID and claim token only, plus bounded correlation data that is independently checked. | Trusted executor; every required stage success/reconciled; application in progress; valid lease. | Database derives valid stages and removed categories from immutable evidence and policy, then in one transaction performs approved cleanup/minimisation, sets tombstone state `deleted`, releases active uniqueness pair, marks request/execution completed, and appends completion audit. Replay returns completed. |
| `list_application_deletion_history` | Admin actor, optional state/date/cursor filters. | Active admin only; dedicated read RPC. | Returns minimal sanitized request/execution/audit projection; never CV text, candidate contact, signed URLs, credentials, or raw payloads. |

Actor IDs may be passed from a server action as claims, but every RPC must validate them against active `profiles` and operation rules. The executor must not be callable by browser clients or n8n using unrestricted service credentials.

## 9. Staged execution and recovery

### 9.1 Required stages

| Stage | Preconditions | Success evidence | Failure/next step |
|---|---|---|---|
| Claim | Approved/blocked/failed request, no active lease. | Locked request/application, unique execution key, lease and fencing token. | Retryable claim failure; no deletion. |
| Mark in progress / block new work | Valid claim. | Application lifecycle set to `deletion_in_progress`; enqueue/claim guards observe it. | Block and recover; do not proceed with unguarded workers. |
| Stop/cancel safe processing | No new claim; inspect processing rows. | Queued/retry-wait jobs cancelled or deletion-blocked; active leases recorded. | Active/unknown provider work blocks. |
| Reconcile processing | Active/expired/manual-review jobs classified. | Worker/provider outcome confirmed; no stale completion path. | Unknown outcome remains blocked. |
| Reconcile email | Inspect tasks/intents. | Pending work cancelled; submitted/uncertain outcomes reconciled. | Sent/uncertain unresolved blocks. |
| Reconcile integration | Inspect tasks/attempts/reconciliations. | No active sync and all provider outcomes confirmed or policy-approved. | `unresolved`/uncertain blocks. |
| Verify Storage paths | Trusted `cv_versions` rows and verified bucket/config. | Every path ownership-validated; object operation plan recorded. | Missing configuration or ambiguous path blocks. |
| Delete Storage objects | Verified paths, idempotent adapter. | Per-object confirmed removal or verified already-absent result. | Partial/unknown result blocks; no DB finalisation. |
| Minimise application data | External stages complete; retention policy approved. | Approved categories removed/redacted; immutable records handled according to policy. | Any unsafe record blocks. |
| Finalise tombstone | Required stages succeeded/reconciled; valid lease. | Atomic DB transaction sets `deleted`, timestamps/request link, clears approved fields, updates ledger/audit. | Transaction rollback leaves in-progress/recoverable state. |

### 9.2 Crash, concurrency, and uncertainty rules

- A request/application lock and unique execution key prevent duplicate claims.
- A claim token and lease fence stale workers. Every worker completion RPC checks the token, execution ID, lifecycle, and stage key.
- Lease expiry is not proof that an external call stopped. Recovery creates a new attempt and reconciles provider state before retry.
- Stage records are append-only. Parent summaries may be updated only by controlled RPCs and never erase stage history.
- Storage removal must be idempotent; already-absent objects may be success only if the adapter can prove they were in the owned path and no conflicting object can exist.
- Provider timeouts are `uncertain`, not success or cancellation.
- Finalisation is idempotent. If the application is already `deleted` with the same request, the RPC returns completed without repeating cleanup. A mismatched request fails.
- A finalisation transaction must not commit if any required stage is missing, failed, uncertain, or only presumed complete.
- Concurrent admin decision/cancellation and executor claim are serialized by request/application locks and state checks.

### 9.3 Finalisation verification contract

`finalize_application_deletion` must not accept caller-supplied stage lists, removed categories, or a success assertion as authority. The database-side finaliser independently verifies, under locks:

1. The request, execution, application, and tombstone IDs all match.
2. The request is in `executing`, the application is `deletion_in_progress`, and the execution lease/fencing token is valid.
3. Every mandatory stage has at least one immutable event for the current execution and required attempt.
4. The latest valid event for every mandatory stage is an acceptable terminal result (`stage_succeeded` or an explicitly approved `stage_reconciled`).
5. No mandatory stage has a later unresolved, failed, or uncertain event.
6. Required external operations have provider/reconciliation evidence, not merely a timeout or caller claim.
7. The stage outcomes satisfy the approved retention/cleanup policy for the current policy version.
8. The application has not already been finalised by a different request.

Removed categories are derived from validated successful stage events and a database-owned allow-list. Caller input may provide correlation data only; arbitrary JSON categories are rejected. If the application is already `deleted` with the same request, the finaliser returns the existing completed result without repeating cleanup. If the request or execution differs, it fails closed. Concurrent finalisers serialize on request/application/execution locks.

### 9.4 Storage deletion adapter

Storage is an **UNVERIFIED** external dependency. The repository contains no bucket configuration, upload path implementation, signed URL route, Storage policy, or `storage.from(...).remove(...)` call. Future execution must remain disabled until production/repository verification establishes:

- actual bucket and deployment configuration;
- trusted object ownership and application-to-object path mapping;
- server-only deletion credentials/authorization;
- path validation that rejects traversal, cross-application paths, and unexpected buckets;
- idempotent behavior for confirmed deletion and already-absent objects;
- distinction between confirmed success, already-absent, partial failure, and unknown outcome;
- retry and reconciliation behavior after timeout/crash;
- protection against deleting another application’s object.

The adapter must receive only trusted `cv_versions.storage_path` rows after locking and validating their application ID. It must never accept arbitrary browser paths, return signed URLs to the deletion audit, or treat deleting a `cv_versions` row as proof of object removal. Partial/uncertain removal blocks finalisation and records a new immutable stage/reconciliation event.

### 9.5 Human and executor trust boundaries

The current application uses `requireActiveProfile()` to bind a Supabase-authenticated user to a validated `profiles` row, then calls a service-role RPC client. **VERIFIED:** this is a server-side control. **NOT PROVEN:** a database function receiving a caller-supplied `p_actor_profile_id` through a service-role connection can independently prove which human initiated that call.

Future human-initiated operations require the following chain:

1. Browser submits to a Next.js server action/route, never directly to a privileged RPC.
2. The server obtains the authenticated Supabase user from the session, resolves the profile through `read_profile_for_auth_user`, and validates active role.
3. The server derives the actor profile ID from that verified session context; it must not trust a hidden form field as identity.
4. The server calls a narrowly scoped RPC with a short-lived server-side correlation/authentication context. The RPC independently validates active profile, role, assignment, request state, and separation of duties. If the Supabase connection cannot carry a verifiable human identity into the database, that remaining trust assumption must be documented and protected by the server-only endpoint boundary, audit correlation, and least-privilege RPC grants.

Executor-only operations are different: they authenticate a trusted server process using a separately managed service identity/secret, not a human profile ID. The executor RPC validates the trusted role, execution key, lease, fencing token, and request/application state. Human actors cannot claim executor identity, and the executor cannot impersonate a reviewer.

The browser and n8n must never receive unrestricted `service_role` credentials. n8n, if used at all, must call a narrowly scoped authenticated endpoint or non-privileged scheduling path; actual executor authority remains server-controlled.

### 9.6 Approved recovery and abandonment

Pending requests keep the existing requester/admin cancellation rules. Approved requests cannot be ordinarily cancelled. A separate `abandon_approved_deletion` or equivalent recovery RPC may restore an application to `active` only when:

- the request is `approved`;
- the application is `deletion_approved`;
- no execution lease has been claimed;
- no destructive stage event exists; and
- an active admin other than the requester provides a mandatory reason.

The RPC locks request and application, records the recovery actor/time/reason in immutable audit evidence, marks the request terminal as abandoned/cancelled-by-recovery (or an explicitly approved equivalent), and restores the application to `active`. It must race safely with claim by taking the same locks and rechecking state. Once `deletion_in_progress` or any destructive stage has started, recovery cannot restore ordinary access; failure leads only to `deletion_blocked`/`failed`, reconciliation, retry, or final `deleted`.

### 9.7 Separate idempotency scopes

| Scope | Key and uniqueness | Exact replay | Mismatched replay | Concurrency / retry rule |
|---|---|---|---|---|
| Request | `request_idempotency_key` unique for the request-creation semantic scope; payload includes application, requester, reason policy version. | Return the original request if all semantic fields match. | Fail without creating a second request. | Application lock plus open-request index. A retry is the same request, not a new deletion. |
| Execution | `execution_key` unique per request/execution claim; payload includes request, application, executor intent, and attempt identity. | Return existing claim/attempt state. | Fail; never attach a new worker to a mismatched lease. | Request/application lock, lease, claim token. A legitimate retry uses a new execution key after prior attempt is blocked/failed and reconciled. |
| Stage event | `event_idempotency_key` unique per execution and semantic stage event; payload includes execution, attempt, stage, event type, provider operation key, and outcome. | Return the original immutable event. | Fail; never overwrite evidence. | Execution lock allocates sequence; provider operation keys are reused for retries after uncertain outcomes where the provider supports idempotency. A new attempt is a new event chain, not a duplicate event. |

An uncertain external result must first be reconciled. Retrying with a new provider operation key before reconciliation could duplicate an external deletion or send; the executor must reuse a provider idempotency key where supported or remain blocked for manual reconciliation.

## 10. Existing system integration guards

Future migrations/code changes must update these paths; this document does not modify them.

| Existing path | Evidence | Required future guard |
|---|---|---|
| `create_application` | `0004` | Do not match/resurrect deleted rows; insert new row; active-only index prevents active duplicates. |
| Dashboard lists/details/metrics | `0012`, `0015`, `src/server/applications/queries.ts` | Ordinary projections include only `active` and `deletion_pending`; `deletion_approved` is available only to the dedicated admin deletion context; `deletion_in_progress`, `deletion_blocked`, and `deleted` return no ordinary application data. |
| Application routes/components | `src/app/dashboard/applications/page.tsx`, `[applicationId]/page.tsx` | Do not render deleted application/candidate data; `notFound` for direct route. |
| Status changes | `0007` `change_application_status`, `src/server/applications/actions.ts` | Allow only `active` and `deletion_pending`; reject approved/in-progress/blocked/deleted. Rejection/cancellation restore `active` transactionally. |
| Assignment | `0007` `assign_application`, `src/server/applications/assignment.ts` | Allow only `active` and `deletion_pending`; reject approved/in-progress/blocked/deleted. |
| Assessment create/result/transition | `0006` | Allow only `active` and `deletion_pending` before approval; reject approved/in-progress/blocked/deleted and fence stale workers. |
| Assessment overrides | `0013`, `0016`, server action | Reject non-active application lifecycle before assignment/assessment checks. |
| Processing enqueue/claim/complete/retry/fail | `0008` | Reject new work and stale worker completion; respect claim token/generation. |
| Email create/claim/dispatch/retry | `0010` | Prevent new disclosure, cancel safe work, fence stale claims, reconcile uncertain intents. |
| Integration request/approval/claim/complete/reconcile | `0009`, integration source/approval code | Reject new source/approval for deleting application; stop/reconcile active sync. |
| Candidate/application summary | `0015`, candidate components | Preserve candidate data but do not expose it through deleted application routes. Candidate-level behavior needs a separate product route/policy. |
| External exports/analytics/backups | No implementation found | Verify separately; deletion completion cannot imply removal from backups/exports. |

## 11. Migration sequencing

The protected migrations `0001`–`0017` remain unchanged. `0018` is an unapproved draft. Because repository state cannot prove whether any environment applied it, the implementation team must first query deployment migration history through an authorised operational process.

### Sequencing decision

**DESIGN DECISION M-001:** do not overwrite or reuse the draft blindly. If deployment verification proves `0018` has never been applied anywhere and repository owners intentionally remove/replace the untracked draft in a separate approved change, a reviewed `0018` may contain the foundation. If any environment applied it, or status cannot be established, preserve it and continue with a new migration number after documenting the deployed shape. Never create competing migrations with the same number.

### Proposed migration phases

#### Phase M1 — lifecycle and uniqueness foundation

- Add non-null application deletion lifecycle fields/checks.
- Preflight duplicate candidate/job rows and deployment state.
- Replace global unique constraint with the non-deleted partial index.
- Add tombstone consistency checks and indexes.
- Add `deleted_by_request_id` initially as a nullable column without its FK, or defer the column until the request table exists.

Dependencies: data preflight and `create_application` compatibility. Backward compatibility: dual-read/dual-write may be needed if application servers deploy separately. Recovery: forward-fix duplicate/index failures; do not blind rollback after tombstones/reapplications exist. Tests: uniqueness/reapplication/concurrency.

#### Phase M2 — request, audit, and permissions

- Add request and append-only audit tables.
- Create request/application FKs first, then add `applications.deleted_by_request_id → application_deletion_requests.id` in a later statement after the request table exists.
- Add separate reviewer attribution for approvals and rejections.
- Add state constraints, open-request uniqueness, idempotency, and audit allow-lists.
- Add request/approve/reject/cancel/history RPCs and grants.

Dependencies: M1 lifecycle. Tests: actor/assignment/self-approval/reason/idempotency and concurrent decisions.

#### Phase M3 — deleted-state enforcement

- Update dashboard reads/metrics, status, assignment, assessments, overrides, processing, email, and integration RPCs with lifecycle guards.
- Add child-row mutation protections that validate both old and new application IDs where reassignment is possible.
- Add tombstone visibility restrictions.

Dependencies: all existing RPC signatures and worker deployment compatibility. Tests: direct RPC bypass, stale worker, deleted detail/list visibility.

#### Phase M4 — execution ledger and recovery

- Add execution parent and append-only stage-event tables; represent starts, outcomes, retries, and reconciliations as new immutable events.
- Add claim/lease/fencing/retry/block/reconcile RPCs.
- Add trusted executor grants only.

Dependencies: verified worker/runtime and external provider identity. Tests: crash/lease/duplicate/uncertainty/partial outcomes.

#### Phase M5 — retention/minimisation operations

- Add only the controlled, policy-approved operations for application-owned cleanup and any immutable-record minimisation.
- Keep restrictive FKs and append-only protections.

Dependencies: legal/compliance decisions and assessment dependency order. Tests: field-level retention, FK integrity, no sensitive audit copying.

#### Phase M6 — finalisation/tombstone protections

- Add finaliser transaction, tombstone immutability trigger, and final active-only uniqueness behavior.
- Add admin history projection and grants.

Dependencies: M1–M5 and verified Storage/provider success contracts. Tests: end-to-end finalisation, idempotent replay, candidate preservation, reapplication.

Every phase requires migration-history verification, preflight output, rollback/forward-recovery notes, automated tests, and staged production rollout. No destructive execution should be enabled merely because the foundation migration succeeded.

## 12. Testing matrix

### Permissions and lifecycle

| Test | Local automation | Provider/production dependency |
|---|---:|---:|
| Assigned recruiter request succeeds | Yes | No |
| Recruiter request for unassigned app fails | Yes | No |
| Admin request for any app succeeds | Yes | No |
| Inactive user fails all operations | Yes | No |
| Recruiter/non-admin approval fails | Yes | No |
| Requester self-approval fails | Yes | No |
| Rejection without reason fails | Yes | No |
| Requester cancellation and admin cancellation reason | Yes | No |
| Approved/executing cancellation fails | Yes | No |
| Duplicate request replay and semantic mismatch | Yes | No |
| Concurrent approval/cancellation has one valid winner | Yes | No |

### Uniqueness and reapplication

- Two active applications for one candidate/job: one succeeds, one fails.
- Pending, approved, blocked, and failed deletion states continue to reject reapplication.
- Only final `deleted` permits a new application.
- Multiple deleted tombstones are allowed.
- A deleted application UUID is never resurrected or reused.
- Concurrent finalisation and new application creation cannot create two non-deleted rows.
- `create_application` does not return a deleted tombstone.

### Security and visibility

- Deleted applications are absent from recruiter/admin ordinary lists and metrics.
- Direct application routes return not-found/no data for deleted rows.
- Deleted CV objects and signed URLs are inaccessible.
- Retained assessment/history content is inaccessible through ordinary application views.
- Admin deletion history works only for active admins and is sanitized.
- Direct RPC invocation cannot bypass active actor, role, assignment, state, or execution grants.
- Browser bundles and n8n workflows contain no service-role secret.

### Execution reliability

- Duplicate execution claims are idempotent.
- Stale worker completion is fenced.
- Expired leases recover without erasing prior attempts.
- Partial Storage removal blocks and resumes safely.
- Uncertain email and Sheets outcomes block until reconciliation.
- Worker crash is simulated before and after every stage.
- Retry after partial success does not duplicate external deletion or audit evidence.
- Finalisation is idempotent and cannot run with missing/uncertain stages.
- Candidate row/profile survives deletion, including the only-application case.

Provider, Storage, n8n, email, and deployed-worker tests cannot be fully automated from this repository and require controlled integration/production verification.

## 13. Final decision register

| ID | Decision | Reason | Evidence | Dependencies / risks | Approval required |
|---|---|---|---|---|---|
| A-001 | Separate deletion lifecycle from recruitment status. | Avoids changing established status checks and keeps privacy lifecycle explicit. | `0004`, `0012`, `0015`, application types. | All reads/writes must add guards. | Architecture approval. |
| A-002 | Partial unique index predicate is `deletion_state <> 'deleted'`. | Keeps pair occupied during pending/approved/executing/blocked/failed; releases only after final deletion. | Existing global unique constraint and approved reapplication policy. | Migration preflight; no blind rollback. | Architecture/data approval. |
| A-003 | Never resurrect/reuse deleted application UUIDs. | Preserves audit identity and avoids stale references. | Application UUID/FK graph. | New application creation must be explicit. | Architecture approval. |
| B-001 | Request reviewer fields separately record approval and rejection actor/time. | Approval-only fields cannot represent rejection evidence. | Phase 1.1 and unapproved `0018` gap. | Schema/state constraints. | Architecture approval. |
| B-002 | Keep existing immutability protections; use controlled minimisation only if approved. | Prevents audit tampering and unsafe broad redaction. | `0005`/`0006`/`0007`/`0009`/`0010` triggers. | Legal basis and narrow operation design unresolved. | Legal/compliance plus architecture. |
| B-003 | New deletion audit is append-only, allow-listed, minimal. | Preserves evidence without copying PII/secrets. | Existing audit model and retention policy. | Must enforce trigger and grants. | Architecture approval. |
| C-001 | Treat assessment narrative/raw JSON as candidate-derived until proven otherwise. | AI-generated output can reproduce CV/personal data. | `0006`, `0012`, `0015`, `0009`. | Explainability/legal retention unresolved. | Legal/compliance and product. |
| C-002 | Retain only approved provenance/minimal decision evidence; delete/redact raw/narrative content. | Minimises derived personal data. | Assessment fields and processing dependencies. | Requires safe minimisation operation and FK ordering. | Legal/compliance and architecture. |
| D-001 | Use parent execution + append-only stage ledger. | Supports retries, uncertainty, crash recovery and audit. | `0008`–`0010` durable states/leases. | Worker/runtime not in repo. | Architecture/operations. |
| D-002 | Trusted server-only executor with lease/fencing; no browser/n8n service-role access. | Separates destructive authority from user actions and untrusted workflow runtime. | `privileged-server.ts`, existing grants, infrastructure constraints. | Deployment design and secret management unresolved. | Security/operations. |
| D-003 | External unknown outcomes block completion. | Timeouts cannot prove cancellation/deletion. | Integration/email uncertain states; no Storage implementation. | Provider reconciliation capabilities unverified. | Operations/provider owners. |
| M-001 | Do not assume draft `0018` is applied; choose replacement/replacement-number strategy only after deployment verification. | Avoids duplicate migration history or accidental schema drift. | Git shows untracked draft only; deployment state absent. | Requires migration-history inspection. | Release owner/DBA. |
| A-004 | `deletion_pending` remains visible and permits ordinary application mutations; approved/in-progress/blocked/deleted states do not. | Resolves the normal-work contradiction without allowing changes after approval. | Approved lifecycle policy and existing RPC paths. | Every read/write path must use the same state matrix. | Architecture approval. |
| B-004 | Recoverable request failure maps to request `failed` plus application `deletion_blocked`; no silent restoration. | Preserves safety after destructive work begins while allowing reconciliation/retry. | Processing/integration failure states and Phase 1.1 policy. | Requires explicit recovery RPC and evidence. | Architecture/operations approval. |
| C-003 | Execution evidence is an immutable event stream; retries/reconciliations append events and never update stage history. | Resolves the apparent conflict between append-only history and stage progression. | Existing immutable history patterns; execution requirements. | Parent summary must be derived/validated against events. | Architecture approval. |
| C-004 | Finalisation derives mandatory-stage success from locked persisted events and policy, not caller-supplied lists/categories. | Prevents a privileged caller from asserting unverified cleanup. | External uncertainty policy and execution design. | Stage policy version and provider evidence must be maintained. | Security/architecture approval. |
| E-001 | Create request/application FK first, then add the nullable application tombstone request FK after request table creation. | Resolves the circular dependency while retaining restrictive FKs. | Application/request relationship. | Deployment migration ordering and backfill. | DBA/release approval. |
| F-001 | Human identity is bound by the authenticated server session before the privileged RPC; executor identity is separate. | A caller-supplied profile ID alone is not proof of human identity. | `requireActiveProfile`, privileged client, current RPC patterns. | Supabase connection does not independently carry human identity; server boundary remains a trust assumption. | Security/operations approval. |
| G-001 | Approved requests have no ordinary cancellation; pre-destructive audited admin abandonment is the only restoration path. | Prevents restoration after destructive work and resolves approved-request ambiguity. | Approved policy and lifecycle locks. | Must race safely with executor claim. | Architecture approval. |
| H-001 | Request, execution, and stage idempotency are separate scopes with semantic replay checks. | Prevents duplicate requests, claims, events, and provider operations. | Existing idempotency patterns in `0008`–`0010`, `0016`. | Provider-specific idempotency remains unverified. | Architecture/operations approval. |
| I-001 | Open-request uniqueness covers exactly `pending`, `approved`, `executing`, `blocked`, and `failed`. | Rejected/cancelled/completed requests release the slot; failed requests continue blocking duplicate work. | Request lifecycle policy. | Partial-index migration and concurrency tests. | Architecture approval. |
| J-001 | Storage deletion remains blocked until bucket, ownership, authorization, idempotency, and outcome semantics are verified. | Database metadata deletion is not Storage deletion proof. | No Storage implementation in repository. | Production/provider verification required. | Operations/security approval. |

## 14. Settled versus unresolved architecture

### Phase 1.2.1 consistency review

- **A:** The application state matrix is authoritative: `active` and `deletion_pending` are ordinarily visible and mutable; `deletion_approved` is admin deletion-context only and blocked for ordinary mutations; `deletion_in_progress`, `deletion_blocked`, and `deleted` are hidden and blocked.
- **B:** Request `failed` always maps to application `deletion_blocked`; retry requires reconciliation and a new execution attempt. It never silently restores `active`.
- **C:** Execution stages are immutable events. Starts, outcomes, retries, and reconciliations are new records; parent summaries are controlled projections.
- **D:** Finalisation independently validates identifiers, lease/fencing, mandatory stage events, terminal outcomes, external confirmations, retention policy, and lifecycle before deriving removed categories or committing.
- **E:** The circular application/request FK is resolved by creating the request FK first and adding the tombstone request FK later, while retaining `ON DELETE RESTRICT`.
- **F:** Human authentication is bound at the server session boundary; a supplied profile ID alone is not treated as cryptographic proof. Executor identity is separate and service-controlled.
- **G:** Only pending requests have ordinary cancellation. Approved recovery requires an audited admin abandonment before any destructive stage; after execution begins, only block/reconcile/retry/finalise paths remain.
- **H:** Request, execution, and stage idempotency keys have separate scopes, semantic replay checks, and concurrency locks.
- **I:** The open-request index covers exactly `pending`, `approved`, `executing`, `blocked`, and `failed`.
- **J:** Storage remains an unverified adapter dependency; unknown, partial, or cross-application outcomes block finalisation.

### Settled by repository evidence and approved policy

- Candidate preservation and application-only scope.
- Separate application lifecycle marker.
- Active-only uniqueness with predicate `deletion_state <> 'deleted'`.
- No resurrection/reuse of deleted application UUIDs.
- Separate request and application lifecycle states.
- Independent admin decision and separate execution authority.
- Restrictive FKs and immutability protections remain.
- Append-only execution stages and minimal deletion audit.
- External uncertainty blocks finalisation.
- Database-level authorization and service-only execution boundary.

### Still requiring legal, production, or external approval

- Exact retained fields in consent, assessment, override, history, email, and integration evidence.
- Whether any existing immutable records may be minimised and by what controlled operation.
- Actual Storage bucket/path/policy/delete behavior.
- Deployed worker and provider cancellation/fencing semantics.
- Google Sheets deletion/redaction and row identity.
- Email provider reconciliation and recall limitations.
- n8n credential/workflow boundaries.
- External exports, backups, analytics, and retention obligations.
- Whether any environment applied the untracked `0018` draft.

## 15. Required before implementation begins

1. Verify migration history in every environment and resolve the `0018` replacement strategy.
2. Approve the active-only uniqueness migration after duplicate-data preflight.
3. Approve legal/compliance treatment for each immutable and assessment field group.
4. Verify Storage, workers, n8n, email, Sheets, exports, and backups.
5. Review RPC grants, `SECURITY DEFINER` search paths, actor validation, and fencing design.
6. Write automated database/RPC contract tests before enabling destructive execution.
7. Approve the staged executor and recovery model.
8. Only then implement reviewed migrations and application changes in separate phases.
