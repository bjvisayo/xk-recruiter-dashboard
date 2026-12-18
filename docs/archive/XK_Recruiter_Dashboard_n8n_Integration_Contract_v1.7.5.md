# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7.5  
**Status:** **PROPOSED --- NOT YET APPROVED**  
**Supersedes:** conflicting provisions of v1.7 through v1.7.4 only after explicit approval  
**Baseline:** `n8n_Integration_Contract_v1.7.4.md`  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## 1. Purpose and preserved architecture

This document resolves the remaining destination-snapshot, approval/enqueue,
privilege, and expired-lease issues. Versions 1.7 through 1.7.4 remain
unchanged; this document replaces only conflicting provisions after approval.

This remains documentation only. It does not create migration 0009, execute
SQL, connect to Supabase, or approve provider configuration.

The following remain unchanged:

- Supabase is authoritative.
- Google Sheets synchronization is separate from CV screening and assessment.
- Email is a separate workflow.
- Migration 0008 `processing_jobs` and `claim_token` fencing are unchanged.
- Migration 0007 actor types remain `user` and `system`.
- The migration sequence remains 0007, 0008, 0009, 0010, 0011, 0012.
- One agency is deployed per Supabase project.
- Pending/rejected requests have NULL operational status and `active_sync=false`.
- Approved payloads, application identity, active-operation uniqueness,
  idempotency, retries, and reconciliation safeguards remain in force.

## 2. Database facts relevant to this contract

Migration 0002 defines `public.agency_settings.id uuid` as the primary key,
with a unique singleton key of `agency`. It does not define a destination
registry. Applications have no `agency_id`; current agency isolation is the
separate-project deployment boundary.

Migration 0008 grants its worker RPCs to `service_role`, revokes direct table
access, and fences every existing worker mutation with worker identity,
`claim_token`, and an unexpired lease. The repository does not verify a
separate custom n8n database role.

## 3. Immutable destination snapshot

### 3.1 Snapshot captured at approval

Admin approval must capture the exact provider configuration that determines
the write target. Add an immutable `destination_snapshot jsonb` (or an
equivalent typed immutable version record) to the approved task.

The snapshot must contain, at minimum:

```text
integration_key
destination_id
destination_key
google_spreadsheet_id
google_sheet_gid
google_tab_title
```

`google_sheet_gid` is numeric when the provider supplies it. If the provider
requires additional target-defining values—such as a fixed range, worksheet
identity, or provider account/configuration identity—they must also be
captured. Credentials and access tokens must never be stored in the snapshot.

The approved snapshot must also have a canonical `destination_snapshot_version`
and `destination_snapshot_hash`. The hash covers the exact canonical JSON or
typed values used by the worker.

### 3.2 Approval and worker behavior

The Admin approval transaction must:

1. authenticate through the trusted application-server boundary;
2. recheck Admin role, active state, application ownership, and destination
   ownership;
3. load the current destination registry configuration;
4. validate all required provider target fields;
5. build and hash the immutable destination snapshot;
6. build and hash the allowlisted application payload snapshot;
7. record approval actor and timestamp;
8. acquire the active-operation lock; and
9. set operational `status='queued'` in the same transaction.

The worker must use the task’s approved destination snapshot. It must not
re-read mutable registry spreadsheet IDs, tabs, gids, or target configuration
when processing the task.

A later destination-registry change affects only future approvals. It must not
silently redirect an already approved task.

### 3.3 Immutability enforcement

The snapshot immutability trigger must reject changes after approval to:

- `destination_snapshot`;
- destination snapshot version and hash;
- integration key, destination ID, destination key, and entity identity;
- application payload, payload version, and payload hash; and
- approval actor, timestamp, and idempotency identity.

Only operational fields may change through guarded RPCs: status, provider
outcome, reconciliation flag, retry/error fields, active ownership, leases,
claim token, provider-attempt phase/identity, row locator, synced timestamp,
and update timestamp.

## 4. Atomic approval and enqueue responsibilities

### 4.1 Approval is the queue transition

Approval is one transaction containing all of the following:

- Admin authorization recheck;
- application and destination ownership checks;
- payload allowlist validation;
- destination configuration validation;
- immutable payload snapshot creation;
- immutable destination snapshot creation;
- payload and destination hashes;
- approval actor and timestamp;
- active-operation uniqueness acquisition; and
- transition from `(pending, NULL, false)` to
  `(approved, queued, true)`.

The transaction must fail atomically if any validation or uniqueness check
fails. No approved task may exist without a complete snapshot, and no queued
task may exist without approval.

### 4.2 Enqueue function

`enqueue_integration_sync_task` is removed from the public migration-0009 RPC
surface because a separate enqueue step is redundant and risks a race between
approval and queue eligibility.

If an internal helper is useful, it must:

- be called only inside the approval transaction;
- accept an existing locked task ID, not arbitrary payload or destination
  input;
- require `approval_status='approved'` and complete immutable snapshots;
- perform no approval, ownership, or snapshot mutation itself;
- be non-executable by `PUBLIC`, `anon`, `authenticated`, `service_role`, and
  the n8n worker identity; and
- be safe to invoke once or repeatedly inside the same transaction.

There is no externally callable enqueue operation that can create duplicate
work or bypass approval.

## 5. Provider-attempt phases and expired leases

### 5.1 Durable fields

Add operational fields to distinguish preparation from an external attempt:

- `provider_attempt_phase text NOT NULL DEFAULT 'none'`, with values
  `none`, `prepared`, and `started`;
- `provider_attempt_id uuid`, unique per provider attempt;
- `provider_attempt_started_at timestamptz`; and
- optionally `provider_attempt_completed_at timestamptz`.

These fields are not part of the immutable payload or destination snapshots.

### 5.2 Fenced phase transitions

Add worker RPCs or equivalent guarded operations:

`prepare_integration_sync_provider_attempt(task_id, worker_id, claim_token)`

- requires processing status, matching worker, matching token, and an
  unexpired lease;
- creates a new provider attempt ID;
- sets phase `prepared`; and
- does not authorize a provider request yet.

`start_integration_sync_provider_attempt(task_id, worker_id, claim_token)`

- requires the same full fencing predicates;
- requires phase `prepared`;
- sets phase `started` and `provider_attempt_started_at` immediately before
  the external request; and
- is the final database operation before the Google Sheets side effect.

The worker must not call Google Sheets before the `started` marker commits.

### 5.3 Lease recovery

When an ordinary processing lease expires:

- phase `prepared` means the worker had not crossed the approved side-effect
  boundary. Recovery may safely clear the claim, reset phase to `none`, and
  requeue the task with deterministic backoff, provided no external request
  could have been issued through the controlled worker sequence;
- phase `started` means Google may have accepted the write. Recovery must set
  `provider_outcome='uncertain'`,
  `reconciliation_required=true`, operational status `failed`, clear the
  worker lease/token, and retain `active_sync=true`; and
- phase `none` is recoverable only when the task was never in a provider
  attempt and the recovery function can prove no side effect was authorized.

An expired task must never be automatically retried when phase `started`.
Uncertain resolution requires Admin reconciliation.

### 5.4 Retry reset

For a confirmed provider failure or an Admin-confirmed-not-applied result:

- retain the task’s logical `idempotency_key`; it identifies the approved
  synchronization operation and immutable snapshots;
- create a new `provider_attempt_id` and increment the attempt number;
- reset phase to `none` before the new claim/prepare cycle;
- clear the prior started timestamp after its outcome is durably recorded;
- retain `active_sync=true`; and
- return the task to `queued` with deterministic backoff.

The task idempotency key is retained because the approved logical operation
and destination snapshots have not changed. Each provider attempt has a new
attempt identity, preventing attempt identity reuse and preserving safe
reconciliation semantics.

## 6. Safe uncertain-outcome reconciliation

The worker RPC
`mark_integration_sync_outcome_uncertain(task_id, worker_id, claim_token,
error_code, error_summary)` must require a matching task, worker, claim token,
and unexpired lease before it changes state. It sets uncertainty, clears the
lease/token, and retains active ownership.

Only the authorized Admin reconciliation RPC may resolve that state.

For an Admin decision of `confirmed_not_applied`, the RPC must:

1. verify the Admin through the application-server identity boundary;
2. verify provider evidence or a documented adapter guarantee that the write
   was not applied;
3. recheck the immutable destination and payload snapshots;
4. clear `reconciliation_required` only after steps 1--2 succeed;
5. set `provider_outcome='confirmed_failure'`;
6. reset provider-attempt phase to `none`;
7. retain `active_sync=true`;
8. retain the original task `idempotency_key`; and
9. set `status='queued'` with the approved retry schedule.

The original idempotency key is retained because this is a retry of the same
approved logical operation. A new `provider_attempt_id` is created before the
next external request.

An absent row after a timeout is not provider evidence that no write occurred.
It remains uncertain unless the provider or adapter establishes no-apply
semantics. Multiple rows or mismatched contents require Admin reconciliation;
they never permit a replacement append.

Normal worker retry cannot clear uncertainty or resolve reconciliation.

## 7. Complete worker fencing requirements

Every worker mutation RPC must verify, both before transition calculation and
in the final update predicate:

1. task ID;
2. worker identity matching the current owner;
3. matching claim token; and
4. `lease_expires_at > pg_catalog.clock_timestamp()`.

This applies to:

- lease renewal;
- provider-attempt preparation;
- provider-attempt start;
- completion;
- confirmed-failure retry;
- permanent failure; and
- uncertain-outcome recording.

A stale worker must never complete, retry, fail, start an external attempt,
record uncertainty, or release `active_sync` after losing its claim.

Admin reconciliation is not a worker mutation and uses Admin authorization,
the application-server boundary, and row locking instead of a worker lease.

## 8. Exact privileges and function grants

### 8.1 Tables

Migration 0009 should:

- enable RLS on new tables;
- revoke table privileges from `PUBLIC`, `anon`, `authenticated`,
  `service_role`, and any verified worker role;
- grant no direct table writes to any runtime identity; and
- expose operations only through guarded RPCs.

The existing migrations establish revocation patterns but do not establish a
separate custom worker role.

### 8.2 Functions

PostgreSQL functions are executable by `PUBLIC` by default unless explicitly
revoked. For every migration-0009 function, first revoke EXECUTE from
`PUBLIC`, `anon`, `authenticated`, and `service_role`, then grant narrowly.

Proposed function matrix:

| Function group | Application server | n8n worker | `authenticated` | `postgres` |
|---|---|---|---|---|
| request/approve/reject | yes, through server boundary | no | no | administrative only |
| reconcile uncertain task | yes, through Admin boundary | no | no | administrative only |
| claim/renew | no browser access; server worker boundary only if used | yes, only through verified worker boundary/role | no | administrative only |
| prepare/start provider attempt | no browser access; worker boundary only | yes, worker only | no | administrative only |
| complete/retry/fail | no browser access; worker boundary only | yes, worker only | no | administrative only |
| mark outcome uncertain | no browser access; worker boundary only | yes, worker only | no | administrative only |
| internal approval helper | internal call only | no | no | administrative only |

The repository verifies only the `service_role` grant pattern from migration
0008. It does not verify a custom role. Therefore the initial safe deployment
must keep the service-role credential in the trusted application server and
place n8n behind an allowlisted worker endpoint. If direct n8n database access
is later approved, a separate worker role must be provisioned and granted only
the worker function signatures above.

`service_role` must not have direct table privileges. Its ability to execute
Admin RPCs is acceptable only because n8n does not possess that credential and
the application server’s endpoint boundary exposes Admin functions only to
authenticated, authorized application-server requests.

### 8.3 Worker endpoint

`N8N_WEBHOOK_SECRET` is a shared server-to-server secret held in the trusted
application server environment and n8n’s credential manager. It is not
browser-visible and must not appear in client responses, logs, or
`NEXT_PUBLIC_*` variables.

The endpoint must authenticate the secret, accept only a fixed worker-operation
allowlist, validate typed inputs, bind worker identity, reject Admin RPCs, and
never forward arbitrary RPC/function names. `postgres` remains an
administrative/migration identity, not a production worker credential.

## 9. Destination and agency ownership

The proposed `integration_destinations` registry references the verified
migration-0002 primary key:

```text
agency_settings_id REFERENCES public.agency_settings(id)
```

Request and approval verify the application exists in the current isolated
deployment and the destination is active and references that deployment’s
singleton `agency_settings` row. A future shared multi-agency schema would
need explicit `agency_id` columns and RLS; migrations 0001--0008 do not
provide that model.

## 10. Required migration-0009 objects

Migration 0009 should include:

- destination registry with UUID `id`, `agency_settings_id`, immutable
  destination identity, and provider configuration references;
- sync tasks with nullable status for pending/rejected requests;
- immutable payload and destination snapshots plus version/hash fields;
- stable `destination_id` and application `entity_id` foreign keys;
- partial unique active-operation index on
  `(integration_key, destination_id, entity_id)`;
- unique logical `idempotency_key`;
- provider attempt phase/ID/timestamp fields;
- non-unique provider row-locator lookup index;
- state, snapshot, destination, and attempt-phase guards;
- snapshot immutability and timestamp triggers; and
- exact function revocations/grants from section 8.

Public runtime RPCs are:

- `request_integration_sync`;
- `approve_integration_sync`;
- `reject_integration_sync`;
- `claim_integration_sync_tasks`;
- `renew_integration_sync_task_lease`;
- `prepare_integration_sync_provider_attempt`;
- `start_integration_sync_provider_attempt`;
- `complete_integration_sync_task`;
- `retry_integration_sync_task`;
- `fail_integration_sync_task`;
- `mark_integration_sync_outcome_uncertain`; and
- `reconcile_integration_sync_task`.

There is no externally callable `enqueue_integration_sync_task`; approval
atomically performs queue eligibility.

All `SECURITY DEFINER` functions use `SET search_path = ''` and fully
qualified references.

## 11. Remaining prerequisites and limitations

1. Provision and verify a separate n8n worker role, or implement and test the
   allowlisted application-server worker endpoint.
2. Confirm the target Supabase role model and exact function grants; custom
   roles are not verified in this repository.
3. Confirm the destination registry schema and provider configuration fields,
   including numeric gid handling.
4. Confirm the provider/adapter’s no-apply evidence needed for safe retry after
   an uncertain result.
5. Confirm durable provider-attempt history requirements; the marker fields
   protect recovery, while a separate attempt-history table may be required
   for complete operational reporting.
6. Confirm application-server session/profile binding and Admin reconciliation
   without changing migration 0007 actor types or action whitelist.
7. Confirm onboarding creates the `agency_settings` singleton before approval.

## 12. Status and guardrails

This document is **PROPOSED --- NOT YET APPROVED**.

Do not modify v1.7, v1.7.1, v1.7.2, v1.7.3, or v1.7.4; create migration
0009; execute SQL; connect to Supabase; modify unrelated files; stage changes;
or commit changes based solely on this document.

