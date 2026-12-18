# XK Recruiter Dashboard — Migration 0009 Schema Design

**Version:** 1.3  
**Status:** **APPROVED — schema design only**  
**Phase:** Phase 2 — final-review correction pass  
**Base design:** `XK_Recruiter_Dashboard_Migration_0009_Schema_Design_v1.2.md`  
**Architecture baseline:** Approved v1.7.8 contract

This is a standalone final targeted correction record for v1.2. It is approved
as schema design only. No SQL has been approved for execution or deployed.
All v1.2 table
definitions, relationships, indexes, RLS model, privileges, RPC boundaries,
retention rules, idempotency rules, evidence rules, audit boundaries, payload
allowlist, migration ordering, and approved decisions remain in force unless
explicitly corrected below. v1.2 remains unchanged.

This document is design notation only. It is not executable SQL and does not
approve or implement migration 0009.

## 1. Preserved architecture and contract

The design continues to use exactly these four tables:

- `integration_destinations`;
- `integration_sync_tasks`;
- `integration_sync_attempts`;
- `integration_sync_reconciliations`.

The one-agency-per-Supabase-project boundary, `agency_settings(id)` ownership,
durable `application_id`, cached provider row locators, and the non-use of
`processing_jobs` remain unchanged. Migration-0007 actor types remain `user`
and `system`; migration-0008 claim-token and lease safeguards remain the worker
model; migration order remains 0007–0012. All v1.2 decisions remain approved
and are incorporated by reference, including duplicate-approval supersession,
destination-derived integration identity, finalized-only immutable attempt
history, non-FK live attempt projection, exact reconciliation evidence,
provider-response crash handling, Admin identity verification, RLS and
privilege boundaries, and atomic RPC boundaries.

## 2. Final state vocabulary

Provider attempt outcomes are immutable and limited to `not_attempted`,
`confirmed_success`, `confirmed_failure`, and `uncertain`. Admin reconciliation
outcomes are `confirmed_applied`, `confirmed_not_applied`, and `unresolved`.
Operational task status remains `NULL` for pending/rejected requests, then
`queued`, `processing`, `retry_wait`, `failed`, or `synced`.

## 3. Correction: expired-lease recovery

The design adds a dedicated trusted recovery operation, provisionally named
`recover_expired_integration_sync_tasks`. It is separate from normal worker
mutations and must not be exposed through the ordinary n8n worker endpoint.

### 3.1 Trusted identity and authorization boundary

The operation may execute only as a verified trusted non-login `SECURITY
DEFINER` RPC owner or through an explicitly provisioned, separately authorized
trusted recovery principal used by server-side recovery code. It has a
fixed/empty `search_path`, fully qualified references, strict ownership checks,
and an auditable invocation boundary. `PUBLIC`, `anon`, `authenticated`, and
the ordinary worker path receive no access. `service_role` receives no direct
recovery grant unless it is the explicitly documented trusted recovery
principal; ordinary application-server and n8n worker credentials cannot call
it.

The recovery RPC does not require an unexpired worker lease. It requires the
opposite condition: a still-present lease that is expired according to the
database clock. This is the only narrowly scoped post-expiry operation.

### 3.2 Locking and eligibility

For each candidate, the RPC locks the task row and verifies, while holding the
lock, that a lease is present and `lease_expires_at < clock_timestamp()` (or an
equivalent database-clock expression). It never trusts a caller-supplied time.
It then re-reads and validates the claim token, claimed worker identity,
`current_attempt_id`, `current_attempt_number`, and
`current_provider_attempt_phase` against the live task projection.

Tasks with no expired lease, a changed claim or projection, an already finalized
attempt, an inconsistent projection, or an already recovered terminal state
are skipped or rejected safely. Recovery never updates a finalized attempt.

### 3.3 Attempt classification

- A `prepared` attempt is finalized as `not_attempted` only when the protocol
  provides durable proof that the provider-call start boundary could not have
  been crossed. Lease expiry alone is never proof.
- A `started` attempt is finalized as `uncertain` when durable provider evidence
  is unavailable. It is never classified as `not_attempted` merely because the
  lease expired, and it is never blindly retried.
- A task with no reserved attempt—`current_attempt_id`,
  `current_attempt_number`, `current_provider_attempt_phase`, and the live
  outcome projection are all null—has no provider attempt to classify. The RPC
  clears the expired lease and claim fields and returns it to the eligible
  pre-preparation state without inserting attempt history.

### 3.4 Atomic finalization and duplicate prevention

For a reserved attempt, immutable attempt insertion and the task transition are
one transaction. The insert must use the locked task's projected task ID,
attempt ID, and attempt number; the task projection, operational status,
`active_sync`, and `reconciliation_required` transition together with the
history insert. For `uncertain`, the v1.2 failed/active/reconciliation-required
state is retained. For proven `not_attempted`, only the approved safe requeue
transition is applied.

The same transaction clears the expired lease, claim token, and claimed worker
fields. Unique attempt identity, locked live projection checks, the still-
expired lease predicate, and atomic rollback prevent duplicate recovery and
duplicate history insertion. A conflict or failed proof leaves the task for a
safe audited outcome; it cannot modify or overwrite a finalized attempt. The
operation emits the required migration-0007-compatible audit event.

### 3.5 Fencing guarantee

This recovery operation does not weaken normal worker fencing. Preparation,
start, finalization, renewal, and every other normal worker mutation continue
to require a valid unexpired lease and matching claim token inside the
transaction. Recovery has a separate trusted authorization rule, requires an
expired lease, cannot be routed through n8n's ordinary worker endpoint, and
cannot be used as a normal worker mutation.

## 4. Correction: reconciliation schema consistency

The v1.2 reconciliation evidence fields are explicitly part of the proposed
`integration_sync_reconciliations` table definition. They are not described as
fields that were already present in v1.1. In addition to `task_id`,
`attempt_id`, reconciliation outcome, evidence type, sanitized summary,
provider operation reference when applicable, Admin actor, and resulting task
state, the table includes:

- `evidence_task_id`;
- `evidence_attempt_id`;
- `evidence_destination_id`;
- `evidence_spreadsheet_id`;
- `evidence_sheet_gid`;
- `evidence_snapshot_hash`;
- `observed_at` (observation time);
- `matched_row_count`;
- `duplicate_row_count`.

Required consistency constraints are:

- `evidence_task_id = task_id`;
- `evidence_attempt_id = attempt_id`, and the attempt is finalized immutable
  history belonging to `task_id`;
- `evidence_destination_id` equals the task's approved destination snapshot;
- `evidence_spreadsheet_id` and `evidence_sheet_gid` equal the approved
  destination snapshot's spreadsheet and numeric tab identity;
- `evidence_snapshot_hash` equals the approved snapshot hash;
- `observed_at` is required and is not later than the database clock;
- `matched_row_count` and `duplicate_row_count` are required non-negative
  integers;
- reconciliation rows are append-only and the v1.2 idempotency rule uniquely
  identifies a decision for a task and finalized attempt.

The proposed indexes must support `(task_id, attempt_id)`,
`(evidence_task_id, evidence_attempt_id)`,
`(evidence_destination_id, evidence_spreadsheet_id, evidence_sheet_gid)`, and
`evidence_snapshot_hash`. The reconciliation RPC locks and validates the task,
finalized attempt, approved destination snapshot, and all evidence identity
fields in one transaction before insertion.

## 5. Required atomic RPC boundary addition

In addition to all v1.2 boundaries, expired-lease recovery has one atomic
boundary per recovered task: trusted authorization, database-clock expiry
validation, claim/attempt/phase validation, proof-based attempt
classification, immutable history insertion when applicable, lease/claim
clearing, audit, and task transition.

## 6. Remaining implementation dependencies

1. Exact request-key scope and approved-key encoding.
2. Canonical serialization, hashing, and source mapping for all Sheets fields.
3. Provider guarantees for exact positive/negative evidence and duplicate-row
   detection.
4. Any verified durable provider-operation reference mechanism; otherwise the
   uncertain fallback is mandatory.
5. Deployed Supabase function ownership, RLS behavior, exact grants, and the
   separately authorized recovery principal/path.
6. Application-server session/actor derivation, worker endpoint controls, and
   the trusted recovery invocation path.
7. Durable worker start-boundary proof needed to classify a prepared attempt as
   `not_attempted` during recovery.
8. Final migration-0007 audit action mapping.
9. Snapshot/evidence retention and redaction rules.
10. Whether a separately approved attempt-event/reservation table is needed.

## 7. Revision summary and status

v1.3 preserves v1.2 and adds the narrowly authorized
`recover_expired_integration_sync_tasks` operation, including database-clock
expiry locking, claim/attempt/phase validation, proof-based
`not_attempted` recovery, `uncertain` recovery for started attempts without
durable evidence, atomic immutable history and task transitions, lease/claim
clearing, duplicate-recovery prevention, no-reserved-attempt handling, and the
non-weakening relationship to normal worker fencing. It also explicitly defines
all v1.2 reconciliation evidence identity and observation fields, their
consistency constraints, and supporting indexes.

**APPROVED — schema design only**

The migration is not approved or implemented. No migration 0009, executable
SQL, SQL execution, Supabase connection/change, application or environment
change, Git staging, or Git commit was performed. v1.2 and earlier documents
remain unchanged.
