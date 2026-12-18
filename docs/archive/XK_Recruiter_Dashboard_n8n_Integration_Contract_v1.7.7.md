# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7.7  
**Status:** **PROPOSED --- NOT YET APPROVED**  
**Supersedes:** conflicting provisions of v1.7 through v1.7.6 only after explicit approval  
**Baseline:** `n8n_Integration_Contract_v1.7.6.md`  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## 1. Purpose and preserved architecture

This document resolves the conflict between immutable provider-attempt history
and later Admin reconciliation. It also distinguishes attempts that never
reached the provider from confirmed failures and defines reconciliation state
transitions.

Versions 1.7 through 1.7.6 remain unchanged. This document replaces only
conflicting provisions after approval. It is documentation only and does not
create migration 0009, execute SQL, connect to Supabase, or approve provider
configuration.

The following remain unchanged:

- Supabase is authoritative.
- Sheets synchronization is separate from CV screening and email.
- Migration 0008 `processing_jobs` uses claim-token and lease fencing.
- Migration 0007 actor types remain `user` and `system`.
- Pending/rejected requests have NULL operational status and
  `active_sync=false`.
- Approved payload and destination snapshots are immutable.
- Stable destination identity, active-operation uniqueness, hidden
  `application_id` matching, idempotency, bounded retries, and one-agency-per-
  Supabase-project isolation remain required.
- Migration order remains 0007, 0008, 0009, 0010, 0011, 0012.

## 2. Immutable attempt history and reconciliation history

### 2.1 Provider attempts remain immutable

`public.integration_sync_attempts` records one completed provider attempt and
is append-only. Its original `provider_outcome`, phase, timestamps, errors,
and attempt identity are never overwritten by later reconciliation.

Minimum fields remain:

- `id uuid PRIMARY KEY`;
- `integration_sync_task_id uuid NOT NULL REFERENCES public.integration_sync_tasks(id) ON DELETE RESTRICT`;
- positive `attempt_number`;
- worker identity;
- phase and phase timestamps;
- provider outcome;
- sanitized error code/summary;
- creation/completion timestamps.

The task-level `provider_attempt_id`, `provider_attempt_phase`,
`provider_attempt_started_at`, current provider outcome, and reconciliation
flags represent only the latest active/current attempt. The attempt table
preserves every prior completed attempt.

### 2.2 New append-only reconciliation table

Migration 0009 should also add:

`public.integration_sync_reconciliations`

Proposed fields:

- `id uuid PRIMARY KEY`;
- `integration_sync_task_id uuid NOT NULL REFERENCES public.integration_sync_tasks(id) ON DELETE RESTRICT`;
- `integration_sync_attempt_id uuid NOT NULL REFERENCES public.integration_sync_attempts(id) ON DELETE RESTRICT`;
- `admin_profile_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT`;
- `outcome text NOT NULL`, one of `confirmed_applied`,
  `confirmed_not_applied`, or `unresolved`;
- `evidence_summary text NOT NULL`, sanitized and bounded;
- optional bounded `evidence_reference text` containing a safe provider
  execution/reference identifier, never credentials or signed URLs;
- `previous_task_status text NOT NULL`;
- `resulting_task_status text NOT NULL`;
- `previous_reconciliation_required boolean NOT NULL`;
- `resulting_reconciliation_required boolean NOT NULL`;
- `created_at timestamptz NOT NULL`.

Each row links the decision to the exact task and original provider attempt.
Reconciliation rows are inserted, never updated or deleted. A later decision
creates another row and cannot overwrite prior evidence.

### 2.3 Attempt and reconciliation uniqueness/indexes

`integration_sync_attempts` should enforce:

- `UNIQUE (integration_sync_task_id, attempt_number)`;
- unique attempt UUID; and
- indexes on task/attempt history, provider outcome/time, and worker/time.

`integration_sync_reconciliations` should include:

- an index on `(integration_sync_task_id, created_at DESC)`;
- an index on `(integration_sync_attempt_id, created_at DESC)`;
- an index on `(outcome, created_at DESC)`; and
- an index on `admin_profile_id` and `created_at DESC`.

There must be no uniqueness rule that prevents more than one reconciliation
decision for an attempt. A later decision is historical and must remain
traceable.

Both tables use restrictive foreign keys. Attempts cannot be deleted while a
reconciliation references them, and tasks cannot be deleted while either
history table references them.

### 2.4 Append-only permissions and retention

Revoke table privileges from `PUBLIC`, `anon`, `authenticated`, `service_role`,
and any worker role. No runtime identity may update or delete either history
table.

Attempt rows are inserted by trusted worker RPCs and reconciliation rows by
the Admin reconciliation RPC. Internal database operations may insert them
only within the same guarded state transition.

Retention must preserve both tables for at least the parent task’s operational
and audit retention period. Unresolved attempts and reconciliation decisions
must not be purged by ordinary retry cleanup. Any later purge requires an
explicit approved retention workflow and must preserve the parent task’s
minimal audit reference.

## 3. Provider outcomes

The allowed completed attempt outcomes are:

- `not_attempted`;
- `confirmed_success`;
- `confirmed_failure`; and
- `uncertain`.

### 3.1 `not_attempted`

`not_attempted` is permitted only when the system can establish that the
provider operation was never authorized or issued. The principal case is a
lease expiring while the task is in phase `prepared`, before the fenced
`started` marker was committed.

The recovery operation must record the prepared attempt as `not_attempted`,
not as a provider failure, then clear the provider-attempt task fields and
requeue the task with bounded deterministic backoff if attempts remain.

An unverified timeout, connection loss, crash after phase `started`, or lost
provider response is never `not_attempted`. Those outcomes are `uncertain`.

### 3.2 Confirmed failure and uncertainty

`confirmed_failure` requires provider or adapter evidence that the write was
not applied. It may enter the normal bounded retry path.

`uncertain` means the provider may have accepted or completed the write. It
sets task status `failed`, `reconciliation_required=true`, clears the worker
lease/token, and retains `active_sync=true`. Normal worker retry is prohibited.

## 4. Reconciliation outcomes and transitions

Only the authorized Admin reconciliation RPC may insert a reconciliation row
or resolve an uncertain task. The application server authenticates the Admin
session and derives the profile UUID; the RPC rechecks the profile’s active
Admin role but does not independently authenticate the caller.

Every reconciliation transaction must:

1. lock the task;
2. load the immutable payload and destination snapshots;
3. load the exact provider attempt;
4. verify Admin authorization through the application-server boundary;
5. validate provider evidence and hidden `application_id` matching;
6. insert an immutable reconciliation history row; and
7. update the task only according to the selected outcome.

### 4.1 `confirmed_applied`

Permitted only when sufficient evidence establishes that exactly one matching
destination row contains the approved snapshot, or the provider confirms the
same result with a reliable operation reference.

Transition:

```text
provider_outcome              = confirmed_success
reconciliation_required       = false
status                        = synced
active_sync                   = false
synced_at                     = current timestamp
provider_attempt_phase        = none
```

The original uncertain attempt remains unchanged in
`integration_sync_attempts`; the reconciliation table records the decision.
No new provider attempt is created.

### 4.2 `confirmed_not_applied`

Permitted only when provider evidence or a documented adapter guarantee proves
the original operation was not applied. An absent row after a timeout alone is
not sufficient.

Transition:

```text
provider_outcome              = confirmed_failure
reconciliation_required       = false
status                        = queued
active_sync                   = true
provider_attempt_phase        = none
provider_attempt_id           = NULL until a new attempt is prepared
```

The original task-level logical `idempotency_key` is retained because the
approved payload and destination snapshot have not changed. The next provider
operation receives a new `provider_attempt_id` and attempt number. The prior
uncertain attempt remains permanently recorded as uncertain, and the
reconciliation row records why retry became safe.

### 4.3 `unresolved`

Used when evidence is insufficient, multiple matching rows exist, contents do
not match, or provider outcome cannot be established.

Transition:

```text
provider_outcome              = uncertain
reconciliation_required       = true
status                        = failed
active_sync                   = true
```

No automatic retry, append, active-lock release, or new provider attempt is
permitted. A later Admin decision creates another reconciliation history row.

## 5. Row matching and evidence requirements

The worker and reconciliation service search using the hidden durable
`application_id`. `destination_row_key` remains only a cached provider
locator and is never business identity.

- Exactly one matching row must be verified against the approved snapshot
  before `confirmed_applied`.
- Zero rows after a timeout remain uncertain unless provider evidence proves
  no write occurred.
- Multiple rows require `unresolved` and Admin action.
- Mismatched row contents require `unresolved` unless sufficient evidence
  establishes a valid provider correction.
- No replacement append is permitted merely because a response timed out.

## 6. RPC and fencing responsibilities

All `SECURITY DEFINER` functions use `SET search_path = ''`, fully qualified
references, sanitized errors, and explicit grants.

Every worker mutation verifies task ID, worker identity, matching claim token,
and `lease_expires_at > pg_catalog.clock_timestamp()` before calculating and
again in the final update predicate. This includes:

- lease renewal;
- provider-attempt preparation;
- provider-attempt start;
- completion;
- confirmed-failure retry;
- permanent failure; and
- `mark_integration_sync_outcome_uncertain`.

Required functions include:

- request, approve, and reject operations through the application-server
  boundary;
- claim, renew, prepare, start, complete, retry, fail, and uncertain-outcome
  operations through the worker boundary; and
- `reconcile_integration_sync_task` through the Admin application-server
  boundary.

There is no externally callable enqueue function. Admin approval atomically
creates snapshots, acquires the active-operation lock, and sets status queued.

## 7. Privileges and execution boundaries

The v1.7.6 matrix remains in force:

- Browser: no privileged table or RPC execution.
- Application server: trusted holder of `service_role`, executing Admin and
  worker operations only through allowlisted server-side code.
- n8n: no service-role credential; worker operations only through the
  allowlisted endpoint and shared `N8N_WEBHOOK_SECRET`.
- `postgres`: migrations and administration only.

For every migration-0009 function, revoke EXECUTE from `PUBLIC`, `anon`,
`authenticated`, and `service_role`, then grant `service_role` only to the
application-server execution path. If a separate worker role is later
verified, grant it only worker RPCs; it receives no request, approval,
rejection, or reconciliation functions.

Revoke direct table access from `PUBLIC`, `anon`, `authenticated`,
`service_role`, and any worker role. No custom worker role is claimed as an
existing repository capability.

## 8. Constraint/state consistency review

Migration 0009 must enforce:

- pending/rejected → `status NULL`, no snapshot, `active_sync=false`;
- approved → complete immutable snapshots and `status queued` before claim;
- processing → active ownership, valid lease, claim token, and current
  provider phase;
- prepared expiry → `not_attempted`, safe requeue only;
- started expiry → `uncertain`, reconciliation required, active ownership;
- `confirmed_applied` → synced and active ownership released;
- `confirmed_not_applied` → safely queued, active ownership retained;
- `unresolved` → failed, uncertain, active ownership retained;
- only one active task per
  `(integration_key, destination_id, entity_id)`;
- stable logical idempotency key per approved operation; and
- new provider attempt UUID/number for every retry.

The attempt history and reconciliation history are append-only and cannot be
used to mutate prior evidence. The task’s mutable fields always reflect the
latest guarded transition, while the two history tables preserve the full
decision trail.

## 9. Remaining prerequisites

1. Approve the reconciliation history table and its retention period.
2. Confirm provider evidence and adapter guarantees for `confirmed_not_applied`.
3. Confirm durable attempt-history insertion ordering around crash recovery.
4. Verify the production worker endpoint or provision a separate worker role.
5. Confirm exact function grants and destination registry/snapshot fields.
6. Confirm Admin reconciliation and audit handling without changing migration
   0007 actor types or action whitelist.

## 10. Status and guardrails

This document is **PROPOSED --- NOT YET APPROVED**.

Do not modify v1.7, v1.7.1, v1.7.2, v1.7.3, v1.7.4, or v1.7.5; create
migration 0009; write or execute SQL; connect to Supabase; modify unrelated
files; stage changes; or commit changes based solely on this document.

