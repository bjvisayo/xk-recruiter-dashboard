# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7.6  
**Status:** **PROPOSED --- NOT YET APPROVED**  
**Supersedes:** conflicting provisions of v1.7 through v1.7.5 only after explicit approval  
**Baseline:** `n8n_Integration_Contract_v1.7.5.md`  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## 1. Purpose and preserved architecture

This document resolves the remaining function-privilege and provider-attempt
history issues. Versions 1.7 through 1.7.5 remain unchanged; this document
replaces only conflicting provisions after approval.

This is documentation only. It does not create migration 0009, execute SQL,
connect to Supabase, or approve provider configuration.

The following remain unchanged:

- Supabase is the source of truth.
- Google Sheets synchronization is separate from CV screening and assessment.
- Email is a separate workflow.
- Migration 0008 `processing_jobs` and `claim_token` fencing are unchanged.
- Migration 0007 actor types remain `user` and `system`.
- Pending/rejected requests have NULL operational status and
  `active_sync=false`.
- Immutable payload/destination snapshots, active-operation uniqueness,
  idempotency, bounded retries, and uncertain reconciliation remain required.
- The migration sequence remains 0007, 0008, 0009, 0010, 0011, 0012.

## 2. Execution identities and privilege model

### 2.1 Final intended arrangement

The repository verifies the migration-0008 pattern: direct table access is
revoked, functions are initially revoked from `PUBLIC`, `anon`,
`authenticated`, and `service_role`, and selected functions are granted back
to `service_role`. It does not verify a separate custom n8n Postgres/API role.

The intended runtime arrangement is:

- **Browser:** no privileged table or RPC execution.
- **Application server:** the trusted holder of the Supabase `service_role`
  credential; it executes Admin and worker operations only through server-side
  allowlisted code.
- **n8n:** receives no `service_role` credential and calls only the
  application-server worker endpoint for allowlisted worker operations.
- **`postgres`:** migration and database-administration identity only; not an
  ordinary production worker credential.

The application server authenticates the user session and derives the actor
profile UUID. The RPC rechecks the profile’s role and active state but does
not independently authenticate the user or prove that a caller selected the
correct profile UUID.

### 2.2 Table privileges

Migration 0009 should:

- enable RLS on new tables;
- revoke all table privileges from `PUBLIC`, `anon`, `authenticated`,
  `service_role`, and any separately provisioned worker role;
- grant no direct runtime table writes; and
- expose behavior only through guarded functions.

The application server’s `service_role` ability to execute functions does not
give it direct table access. Its privileged operations remain server-side and
allowlisted.

### 2.3 Function grant rules

PostgreSQL functions are executable by `PUBLIC` by default. For every
migration-0009 function:

1. revoke EXECUTE from `PUBLIC`, `anon`, `authenticated`, and `service_role`;
2. grant back only the intended execution identity; and
3. do not grant browser-facing approval execution.

The current verified deployment has no separate worker role. If one is later
provisioned and verified, it receives only the worker grants shown below.

| RPC | `service_role` | Separate worker role if provisioned | `PUBLIC` / `anon` / `authenticated` | Exposure |
|---|---:|---:|---|---|
| `request_integration_sync` | Yes | No | Explicitly revoked | Application-server only |
| `approve_integration_sync` | Yes | No | Explicitly revoked | Application-server/Admin only |
| `reject_integration_sync` | Yes | No | Explicitly revoked | Application-server/Admin only |
| `claim_integration_sync_tasks` | Yes | Yes | Explicitly revoked | Worker endpoint only |
| `renew_integration_sync_task_lease` | Yes | Yes | Explicitly revoked | Worker endpoint only |
| `prepare_integration_sync_provider_attempt` | Yes | Yes | Explicitly revoked | Worker endpoint only |
| `start_integration_sync_provider_attempt` | Yes | Yes | Explicitly revoked | Worker endpoint only |
| `complete_integration_sync_task` | Yes | Yes | Explicitly revoked | Worker endpoint only |
| `retry_integration_sync_task` | Yes | Yes | Explicitly revoked | Worker endpoint only |
| `fail_integration_sync_task` | Yes | Yes | Explicitly revoked | Worker endpoint only |
| `mark_integration_sync_outcome_uncertain` | Yes | Yes | Explicitly revoked | Worker endpoint only |
| `reconcile_integration_sync_task` | Yes | No | Explicitly revoked | Application-server/Admin only |

`postgres` is not an ordinary grant target in the runtime design. As the
administrative database identity it may perform migrations and controlled
maintenance, subject to platform behavior, but its use is not part of the
n8n or application-server credential flow.

If a separate worker role is not provisioned, n8n still does not receive
`service_role`; the application server invokes the RPC after authenticating
the worker endpoint and allows only the worker function set.

No arbitrary RPC name, Admin operation, or caller-selected actor identity may
be forwarded through that endpoint.

### 2.4 Worker endpoint secret

`N8N_WEBHOOK_SECRET` is a shared server-to-server secret, not literally a
server-only value when n8n must send it. It is held only in:

- the trusted application server environment; and
- n8n’s credential manager.

It must never appear in browser code, `NEXT_PUBLIC_*` variables, ordinary
client responses, logs, or dashboard payloads. The endpoint authenticates the
secret, validates typed inputs, binds the configured worker identity, accepts
only the fixed worker-operation allowlist, rejects all Admin operations, and
does not forward arbitrary function names.

## 3. Immutable destination and atomic approval

At Admin approval, the task captures the complete immutable payload and
destination snapshots, including spreadsheet ID, numeric gid where applicable,
tab identity, integration key, stable destination ID, destination key, and any
other provider configuration that determines the write target. Credentials and
tokens are excluded.

Approval atomically validates Admin authority, application/destination
ownership, payload allowlist, destination configuration, snapshot hashes,
active-operation uniqueness, approval actor/time, and the transition from
`(pending, NULL, false)` to `(approved, queued, true)`.

The worker uses the approved destination snapshot and never re-reads mutable
registry target configuration for an already approved task. Snapshot and
approval fields are protected by a database trigger and guarded RPCs.

There is no externally callable `enqueue_integration_sync_task`. Approval is
the queue transition. An internal helper, if needed, is callable only inside
the locked approval transaction and is revoked from all runtime identities.

## 4. Durable provider-attempt history

### 4.1 Proposed table

Migration 0009 should add an append-only table:

`public.integration_sync_attempts`

Proposed fields:

- `id uuid PRIMARY KEY` — immutable attempt UUID;
- `integration_sync_task_id uuid NOT NULL REFERENCES public.integration_sync_tasks(id) ON DELETE RESTRICT`;
- `attempt_number integer NOT NULL`;
- `worker_id text NOT NULL`;
- `phase text NOT NULL` — `prepared` or `started` for a side-effect attempt;
- `prepared_at timestamptz`;
- `started_at timestamptz`;
- `provider_outcome text NOT NULL` — `confirmed_success`,
  `confirmed_failure`, or `uncertain`;
- `error_code text`;
- `error_summary text`;
- `reconciliation_outcome text` — NULL unless reconciliation occurred;
- `created_at timestamptz NOT NULL`;
- `completed_at timestamptz`.

The row is inserted once the attempt reaches a durable outcome. It is never
updated or deleted. Phase/timestamp values describe the completed attempt,
while the task-level fields describe the currently active/latest attempt.

If in-flight visibility is required before completion, a separate immutable
event table or event rows must be approved; an UPDATE-based mutable history is
not acceptable as an append-only audit record.

### 4.2 Relationship to task-level fields

`integration_sync_tasks` retains the current operational fields:

- `provider_attempt_id` — the current attempt UUID;
- `provider_attempt_phase` — `none`, `prepared`, or `started`;
- `provider_attempt_started_at`;
- current provider outcome and reconciliation flags; and
- current worker lease and claim token.

At `prepare`, the worker creates a new attempt UUID and records it in the
task. At `start`, the task records the started phase immediately before the
provider call. At confirmed success, confirmed failure, uncertain outcome, or
Admin resolution, the terminal attempt record is inserted into
`integration_sync_attempts` before the task is reset or released.

Previous attempts remain in the history table even after task-level fields are
reset for a new retry.

The logical task `idempotency_key` remains stable across safe retries of the
same approved snapshot. Each retry receives a new `provider_attempt_id` and
new attempt number.

### 4.3 Constraints and indexes

The attempt table should enforce:

- `attempt_number > 0`;
- `phase IN ('prepared', 'started')`;
- `started_at IS NOT NULL` when phase is `started`;
- `completed_at IS NOT NULL` for terminal history rows;
- bounded worker/error/reconciliation text;
- `completed_at >= created_at`; and
- immutable provider outcome values after insertion.

Required uniqueness and indexes:

- `UNIQUE (integration_sync_task_id, attempt_number)`;
- unique attempt UUID primary key;
- index on `(integration_sync_task_id, attempt_number DESC)`;
- index on `(provider_outcome, created_at DESC)`; and
- index on `worker_id` and `created_at DESC` where operational review needs it.

The task’s `provider_attempt_id` must correspond to the current attempt created
by the guarded RPC. A task-level current-attempt foreign key may be added only
with a deferrable or otherwise safe creation order; the attempt table’s parent
foreign key is mandatory.

### 4.4 Permissions and retention

Revoke table privileges from `PUBLIC`, `anon`, `authenticated`, `service_role`,
and any worker role. History insertion occurs only through trusted worker,
Admin reconciliation, or database-trigger operations. No runtime identity may
update or delete history.

Retention must preserve attempts for the same operational/audit period as the
parent synchronization task. Deletion of a task is restricted while attempt
history exists. Any later retention purge requires an explicit approved
retention workflow and must not silently remove unresolved uncertainty.

## 5. Expired lease and external side-effect safety

The task-level provider phases remain:

- `none`: no provider attempt authorized;
- `prepared`: attempt identity created, but provider operation not authorized;
- `started`: final fenced marker committed immediately before the external
  provider request.

If a lease expires in `prepared`, recovery may requeue only when the controlled
worker sequence proves no provider request could have been made. It must
record the completed prepared attempt as a confirmed non-side-effect failure.

If a lease expires in `started`, recovery must append an uncertain attempt
history row, set task status `failed`, set `provider_outcome='uncertain'`, set
`reconciliation_required=true`, clear lease/token fields, and retain
`active_sync=true`.

No automatic retry is permitted after a possible external side effect. Admin
reconciliation must verify the hidden `application_id`, row contents, and
provider evidence before marking success or returning the task to safe retry.

## 6. Worker fencing and RPC responsibilities

Every worker mutation must verify task ID, worker identity, matching claim
token, and an unexpired lease both before calculating the transition and in the
final update predicate.

This includes lease renewal, provider preparation, provider start, completion,
confirmed-failure retry, permanent failure, and uncertain-outcome recording.

`mark_integration_sync_outcome_uncertain` must set uncertainty, clear the
worker lease/token, retain active ownership, and append attempt history. It
must not be callable by Admin/browser identities as a substitute for
reconciliation.

`reconcile_integration_sync_task` is application-server/Admin only. A
confirmed-not-applied decision clears reconciliation only after verified
provider evidence, retains the task idempotency key, creates a new provider
attempt identity on retry, and sets the task safely queued while retaining
active ownership.

## 7. Required migration-0009 RPC matrix

All functions use `SECURITY DEFINER`, `SET search_path = ''`, fully qualified
references, sanitized errors, and explicit grants:

| RPC | Internal or external | `service_role` | Worker role if verified | Browser roles |
|---|---|---:|---:|---|
| `request_integration_sync` | Server-side external | Yes | No | Revoked |
| `approve_integration_sync` | Server-side external | Yes | No | Revoked |
| `reject_integration_sync` | Server-side external | Yes | No | Revoked |
| `claim_integration_sync_tasks` | Worker external | Yes through endpoint | Yes | Revoked |
| `renew_integration_sync_task_lease` | Worker external | Yes through endpoint | Yes | Revoked |
| `prepare_integration_sync_provider_attempt` | Worker external | Yes through endpoint | Yes | Revoked |
| `start_integration_sync_provider_attempt` | Worker external | Yes through endpoint | Yes | Revoked |
| `complete_integration_sync_task` | Worker external | Yes through endpoint | Yes | Revoked |
| `retry_integration_sync_task` | Worker external | Yes through endpoint | Yes | Revoked |
| `fail_integration_sync_task` | Worker external | Yes through endpoint | Yes | Revoked |
| `mark_integration_sync_outcome_uncertain` | Worker external | Yes through endpoint | Yes | Revoked |
| `reconcile_integration_sync_task` | Server-side Admin external | Yes | No | Revoked |

For each function, migration SQL must first revoke EXECUTE from `PUBLIC`,
`anon`, `authenticated`, and `service_role`, then grant only the intended
runtime identity. The apparent `service_role` grant is safe only because the
credential is held by the application server and n8n reaches only the
allowlisted endpoint, never Supabase with that credential.

`postgres` is not a runtime grant target; it is reserved for migrations and
administration. A separately provisioned worker role is not an existing
repository capability and must not be claimed until verified.

## 8. Preserved identity and agency safeguards

The active-operation index remains:

```text
UNIQUE (integration_key, destination_id, entity_id)
WHERE active_sync = true
```

`application_id` remains the durable hidden Sheets identity;
`destination_row_key` remains only a cached provider locator. Destination
ownership is checked against the proposed registry’s
`agency_settings_id REFERENCES public.agency_settings(id)` within the
one-agency-per-project boundary.

The exact approved payload allowlist remains the ten visible columns plus
hidden `application_id`. Migration 0007 actor types and its action whitelist
remain unchanged.

## 9. Remaining prerequisites

1. Provision and verify a separate worker role or complete the allowlisted
   application-server worker endpoint.
2. Confirm the target Supabase function-grant behavior and exact deployment
   roles; custom worker roles are not verified in this repository.
3. Approve the append-only attempt-history table and its retention period.
4. Confirm the provider adapter’s no-apply evidence for safe retry.
5. Confirm Admin reconciliation and audit handling without changing migration
   0007 actor types or action whitelist.
6. Confirm the destination registry, snapshot field types, and onboarding of
   the `agency_settings` singleton.

## 10. Status and guardrails

This document is **PROPOSED --- NOT YET APPROVED**.

Do not modify v1.7, v1.7.1, v1.7.2, v1.7.3, or v1.7.4; create migration
0009; execute SQL; connect to Supabase; modify unrelated files; stage changes;
or commit changes based solely on this document.

