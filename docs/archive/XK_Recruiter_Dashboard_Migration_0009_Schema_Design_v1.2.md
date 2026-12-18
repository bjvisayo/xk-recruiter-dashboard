# XK Recruiter Dashboard — Migration 0009 Schema Design

**Version:** 1.2  
**Status:** **DESIGN PROPOSAL — FINAL APPROVAL REQUESTED**  
**Phase:** Phase 2 — final-review correction pass  
**Base design:** `XK_Recruiter_Dashboard_Migration_0009_Schema_Design_v1.1.md`  
**Architecture baseline:** Approved v1.7.8 contract

This is a standalone correction record for the v1.1 design. All v1.1 table
definitions, relationships, indexes, RLS model, privileges, RPC boundaries,
retention rules, migration ordering, and payload allowlist remain in force
unless explicitly corrected below. Version v1.1 remains unchanged.

This document is design notation only. It is not executable SQL and does not
approve or implement migration 0009.

## 1. Preserved four-table architecture

The design continues to use exactly:

- `integration_destinations`;
- `integration_sync_tasks`;
- `integration_sync_attempts`;
- `integration_sync_reconciliations`.

The existing one-agency-per-Supabase-project boundary remains. Destination
ownership uses `agency_settings(id)`. `application_id` remains the durable
Google Sheets identity, and provider row locators remain cached references.
`processing_jobs` is not reused or modified. Migration-0007 actor types remain
`user` and `system`; migration-0008 claim-token and lease fencing remain the
worker model; migration order remains 0007–0012.

## 2. Final state vocabulary

Provider attempt outcomes are immutable and limited to:

- `not_attempted`;
- `confirmed_success`;
- `confirmed_failure`;
- `uncertain`.

Admin reconciliation outcomes are separate and limited to:

- `confirmed_applied`;
- `confirmed_not_applied`;
- `unresolved`.

Operational task status is separate: `NULL` for pending/rejected requests,
then `queued`, `processing`, `retry_wait`, `failed`, or `synced`.

## 3. Correction: duplicate approval

### 3.1 Two idempotency phases

`request_idempotency_key` applies before approval. A repeated request returns the
existing task: pending stays pending, rejected stays rejected, and approved
returns the existing approved operation. A new request key is required to begin
a new approval cycle after rejection.

`approved_operation_idempotency_key` is NULL until approval. Atomic approval
locks the pending task, verifies the Admin actor and ownership, derives the
integration key from the destination, builds the explicit payload and
destination snapshots, canonicalizes them, hashes them, and only then computes
the approved-operation key.

The approved key is derived from the integration key, stable destination ID,
application ID, approved payload hash, and approved destination-snapshot hash.
It remains stable across safe retries. A new approved snapshot or reassessment
gets a new key. Exact canonical encoding remains an implementation dependency.

### 3.2 Existing approved key

If the computed key already belongs to an identical approved task, one
transaction must:

1. lock the pending task and canonical approved task;
2. verify destination, application, snapshots, and hashes are identical;
3. mark the pending task `rejected`, with `operational_status = NULL`,
   `active_sync = false`, and a bounded duplicate/superseded reason naming the
   canonical task;
4. write a migration-0007-compatible audit event; and
5. return the existing approved task as the idempotent result.

This prevents an orphaned pending task and prevents a second active operation.
If the key collides but any identity or snapshot differs, approval fails closed
and changes neither task. That is a key-generation defect, not permission to
overwrite an approved operation.

Required uniqueness remains: request key, approved key when non-null, and the
partial active-operation key `(integration_key, destination_id, application_id)`
for approved active work.

## 4. Correction: destination-derived integration identity

The caller supplies `destination_id`, never an arbitrary integration key.
Trusted server-side logic locks and loads the destination, derives its
`integration_key`, and writes the task key. The v1.1 composite foreign key
`(destination_id, integration_key) -> integration_destinations(id,
integration_key)` remains as a database-level consistency guard.

The same derivation is required during request, approval, claim, and
reconciliation validation. A caller-supplied mismatching key is rejected, not
normalized silently.

## 5. Correction: current-attempt projection

The task retains these operational projection fields:

- `current_attempt_id`;
- `current_attempt_number`;
- `current_provider_attempt_phase`;
- `current_attempt_outcome`.

`integration_sync_attempts` remains finalized immutable history. It contains no
`reconciliation_outcome` column. The finalized row is inserted only when the
attempt is terminally classified.

### 5.1 Projection lifecycle

1. Before preparation, all current-attempt fields are null.
2. Fenced preparation reserves a fresh UUID and number, increments
   `attempt_count`, sets the current ID/number, phase `prepared`, and outcome
   NULL in one transaction. No incomplete history row is inserted.
3. Fenced start changes the phase to `started` and commits before the provider
   side effect.
4. Fenced finalization verifies the projected ID/number, inserts exactly one
   finalized history row, and updates the task projection atomically:
   `current_provider_attempt_phase = 'completed'` and
   `current_attempt_outcome =` the finalized provider outcome.
5. For `synced`, permanent `failed`, and uncertain `failed`, the latest ID,
   number, phase, and outcome remain populated and match the finalized row.
6. After Admin `confirmed_not_applied`, the next preparation reserves a new ID
   and number and resets only the live projection to `prepared`/NULL. It does
   not erase the prior finalized record.

The terminal phase value is `completed`. It changes only when a new approved
retry is prepared; then it becomes `prepared` for the new attempt. It is never
reset merely because a lease is cleared.

### 5.2 Referential-integrity decision

The final design uses a **non-FK live projection** for `current_attempt_id`.

A deferred composite FK is not safe with finalized-only immutable history:
preparation must reserve an ID before the provider call, but cannot insert a
mutable placeholder attempt row. Adding a reservation table would change the
approved four-table structure.

Mandatory safeguards are:

- preparation locks the task and reserves a fresh ID/number only when no active
  attempt exists;
- finalization locks the task and verifies ID, number, phase, and worker fence;
- unique `(task_id, attempt_number)` and `(id, task_id)` prevent duplicates and
  cross-task references;
- history insertion and projection update are one transaction;
- a consistency-check RPC/report verifies every terminal projection matches a
  finalized history row;
- direct table writes are unavailable to application roles.

A future separately approved reservation/event table could support a deferred
FK without making finalized history mutable, but it is not part of 0009 here.

## 6. Correction: attempt count and retry limits

`attempt_count` starts at zero and increments exactly once, in successful fenced
preparation. Claim, renewal, start, completion, retry scheduling, and
reconciliation do not increment it. For every reserved attempt,
`current_attempt_number = attempt_count`.

After `confirmed_failure`, retry is permitted only while
`attempt_count < max_attempts`. If the failure exhausts the limit, the same
finalization transaction sets `operational_status = 'failed'`,
`active_sync = false`, and `reconciliation_required = false`, retaining the
finalized `confirmed_failure`. No retry task is created; a new approved request
is required. An `uncertain` outcome never becomes an automatic retry.

Permanent failure therefore requires inactive/non-reconciliation state and a
finalized `confirmed_failure` or explicitly approved terminal non-provider
failure. Uncertain failure requires failed/active/reconciliation-required state
and finalized `uncertain` outcome.

## 7. Correction: exact reconciliation evidence

The reconciliation row retains v1.1’s immutable evidence identity fields:

- `task_id`, `attempt_id`;
- `evidence_task_id`, `evidence_attempt_id`;
- `evidence_destination_id`;
- `evidence_spreadsheet_id`, `evidence_sheet_gid`;
- `evidence_snapshot_hash`;
- observation time, matched-row count, duplicate-row count, evidence type and
  sanitized summary;
- provider operation reference when applicable;
- Admin actor and resulting task state.

The reconciliation RPC must verify that evidence task/attempt IDs match the
row, destination/spreadsheet/gid match the approved destination snapshot, and
snapshot hash matches the approved snapshot identity. Evidence must be tied to
the exact task, finalized attempt, spreadsheet, numeric tab identity, and
approved snapshot.

### 7.1 `confirmed_applied`

One of these paths is required:

1. a fresh authoritative read of the exact spreadsheet and `gid` finds exactly
   one managed row whose hidden `application_id` equals the task application and
   whose managed values match the approved snapshot, with zero duplicate
   managed rows for that application on that tab; or
2. a reliable provider operation reference conclusively identifies this task’s
   approved write, exact spreadsheet/tab/destination, and snapshot, and also
   establishes that no duplicate managed row exists.

A cached `destination_row_key` alone is insufficient.

### 7.2 `confirmed_not_applied`

Adequate negative evidence is an authoritative provider operation lookup proving
the exact write was rejected/not committed, or a provider adapter guarantee
plus a fresh exact-tab scan showing zero managed rows for the application ID.
Equivalent provider-supported transaction evidence is acceptable if tied to all
identities above. Timeout alone, an absent row after timeout, a stale locator,
or an unverified client response is never sufficient.

`unresolved` preserves uncertainty and blocks automatic retry. The ordinary
reconciliation RPC can decide unresolved work again, but cannot reopen or
reverse successfully reconciled work. Exceptional correction is separate,
authorized, audited, append-only, and never overwrites evidence.

## 8. Correction: provider-response crash recovery

The repository and migrations 0001–0008 contain no verified durable provider
response inbox, outbox, adapter journal, or external operation-result store.
In-memory responses do not survive process crashes.

If a crash occurs after the provider may have responded but before database
finalization, and no independently durable provider evidence exists, the
attempt is finalized as `uncertain`; task status becomes `failed`,
`active_sync` remains true, `reconciliation_required` becomes true, and the
lease/token are cleared. Normal retry and replacement append are blocked.

A provider operation reference is durable only if it was persisted before the
crash in a verified durable store or is retrieved authoritatively from the
provider. No such mechanism is assumed for migration 0009.

## 9. Crash and fencing model

Every worker mutation checks task ID, worker identity, matching claim token,
unexpired lease, and eligible state inside the transaction. Lease expiry is
checked against the current database clock, not a time-dependent `CHECK`.

- Before preparation: no attempt or side effect; remain/requeue safely.
- After preparation before start: finalize `not_attempted` and requeue only if
  the call is proven not to have begun; otherwise `uncertain`.
- After start before response: `uncertain`; never blind retry.
- After response before DB completion: use only durable evidence; otherwise
  `uncertain`.
- After DB completion: history and task transition are durable; duplicate calls
  cannot insert a second attempt.

## 10. Admin identity and privilege verification

The browser never supplies an Admin profile UUID. The application server
authenticates the user through a verified session, resolves `auth.users` to the
profile UUID, rejects caller-supplied actor overrides, and invokes the RPC from
trusted server-side code. The RPC rechecks `profiles.role = 'admin'` and
`profiles.is_active = true`. A caller-supplied UUID alone is not identity proof.

All four tables retain RLS enabled with no browser-facing table policies.
Direct table privileges are explicitly revoked from `PUBLIC`, `anon`,
`authenticated`, and `service_role`. RLS is defense in depth; the design does
not assume it blocks `service_role`.

Privileged RPCs use `SECURITY DEFINER`, a verified trusted non-login owner, a
fixed/empty `search_path`, fully qualified references, and strict ownership and
actor checks. `PUBLIC`, `anon`, and `authenticated` receive explicit EXECUTE
revokes. `service_role` receives only intended RPC execution grants for trusted
application-server code. No separate worker role is assumed. n8n receives only
the allowlisted worker endpoint and never the service-role credential.

Before implementation, inspect the actual deployed catalog for each function’s
owner, `prosecdef`, function configuration/search path, and grants. The
repository does not prove that a custom owner exists. The eventual migration
must use a verified owner or document the deployment prerequisite. `postgres`
remains migration/administrative only.

## 11. Required atomic RPC boundaries

- Request: derive destination integration key, verify application ownership, and
  apply request-key idempotency in one transaction.
- Approval: Admin verification, ownership, snapshots, hashes, approved key,
  duplicate supersession, audit, and queue transition in one transaction.
- Rejection: rejection audit and null operational status in one transaction.
- Preparation: attempt reservation, count increment, and live projection in one
  transaction.
- Finalization: immutable attempt insertion and task transition in one
  transaction.
- Reconciliation: evidence verification, append-only reconciliation insertion,
  and task transition in one transaction.

There is no public enqueue RPC. Any internal helper must be non-public,
idempotent, and unable to bypass approval or snapshots.

## 12. Remaining implementation dependencies

1. Exact request-key scope and approved-key encoding.
2. Canonical serialization, hashing, and source mapping for all Sheets fields.
3. Provider guarantees for exact positive/negative evidence and duplicate-row
   detection.
4. Any verified durable provider-operation reference mechanism; otherwise the
   uncertain fallback is mandatory.
5. Deployed Supabase function ownership, RLS behavior, and exact grants.
6. Application-server session/actor derivation and worker endpoint controls.
7. Final migration-0007 audit action mapping.
8. Snapshot/evidence retention and redaction rules.
9. Whether a separately approved attempt-event/reservation table is needed.

## 13. Revision summary and status

v1.2 defines atomic duplicate-approval supersession, exact evidence identity and
duplicate-row checks, adequate negative evidence, durable-response crash rules,
finalized projection semantics, attempt-count and retry exhaustion behavior,
destination-derived integration identity, session-derived Admin identity,
catalog verification of function ownership, and the final non-FK live-attempt
decision.

**DESIGN PROPOSAL — FINAL APPROVAL REQUESTED**

The migration is not approved or implemented. No migration 0009, executable
SQL, SQL execution, Supabase connection/change, application or environment
change, Git staging, or Git commit was performed. v1.1 and earlier documents
remain unchanged.
