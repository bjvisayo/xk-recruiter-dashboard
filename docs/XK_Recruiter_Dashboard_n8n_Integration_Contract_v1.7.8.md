# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7.8  
**Status:** **APPROVED — integration contract baseline**  
**Supersedes:** v1.7 through v1.7.7; earlier versions are superseded drafts and are not active implementation references  
**Baseline:** `n8n_Integration_Contract_v1.7.7.md`  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## 1. Purpose and preserved safeguards

This document resolves the semantic conflict between immutable provider-attempt
outcomes and later Admin reconciliation. It also defines sufficient evidence
for confirmed application and prevents ordinary reconciliation from reopening
completed tasks.

Versions 1.7 through 1.7.7 remain unchanged as historical drafts. This
document is the active integration contract baseline. It is documentation only
and does not create migration 0009, execute SQL, connect to Supabase, or
approve provider configuration.

All previous safeguards remain in force:

- Supabase is authoritative.
- Sheets synchronization is separate from screening and email.
- Payload and destination snapshots are immutable.
- `application_id` is the durable Sheets identity; `destination_row_key` is a
  cached provider locator only.
- One active operation is allowed per
  `(integration_key, destination_id, entity_id)`.
- Worker mutations require task ID, worker ID, matching claim token, and an
  unexpired lease.
- n8n receives no `service_role` credential.
- Migration 0007 actor types remain `user` and `system`.
- Migration order remains 0007, 0008, 0009, 0010, 0011, 0012.

## 2. Three separate outcome concepts

### 2.1 Provider attempt outcome

`integration_sync_attempts.provider_outcome` records what happened to one
specific external provider attempt. It is immutable after the attempt history
row is inserted and may be:

- `not_attempted`;
- `confirmed_success`;
- `confirmed_failure`; or
- `uncertain`.

An attempt recorded as `uncertain` remains `uncertain` permanently. Admin
reconciliation never changes that historical value.

### 2.2 Admin reconciliation conclusion

`integration_sync_reconciliations.outcome` records the Admin’s later
conclusion about the attempt. It may be:

- `confirmed_applied`;
- `confirmed_not_applied`; or
- `unresolved`.

This is a separate append-only fact. It does not rewrite the provider attempt
outcome. Multiple reconciliation records may exist for an unresolved attempt,
but no ordinary reconciliation record may be added after the task has reached
a final successfully reconciled or safely requeued state.

### 2.3 Final synchronization task state

The task’s operational `status` describes what the synchronization workflow
may do next:

- `NULL` for pending/rejected requests;
- `queued` for an approved operation eligible for a worker;
- `processing` for a claimed operation;
- `failed` for retryable, uncertain, permanent, or exhausted failure; and
- `synced` for confirmed successful synchronization.

The task must not use `status` or a mutable provider-outcome field to rewrite
the historical outcome of an earlier attempt.

## 3. Corrected task-level fields

Use distinct task-level fields:

- `current_provider_attempt_id uuid` — current/latest attempt;
- `current_provider_attempt_phase` — `none`, `prepared`, or `started`;
- `current_attempt_outcome` — current attempt’s actual provider outcome, NULL
  while unresolved/in flight and terminal only when recorded;
- `reconciliation_required boolean`;
- `last_reconciliation_id uuid` — latest reconciliation record, nullable;
- `last_reconciliation_outcome` — latest Admin conclusion, nullable;
- operational `status`;
- `active_sync boolean`; and
- `synced_at` when the final task state is successfully synced.

`current_attempt_outcome` may be reset to NULL when a new provider attempt is
prepared, because it then describes the new current attempt. The immutable
attempt history remains the authoritative record of every prior attempt.

For an uncertain attempt that is later confirmed applied:

```text
current_provider_attempt_outcome = uncertain
last_reconciliation_outcome      = confirmed_applied
status                           = synced
reconciliation_required          = false
active_sync                      = false
```

For an uncertain attempt that is later confirmed not applied:

```text
current_provider_attempt_outcome = uncertain
last_reconciliation_outcome      = confirmed_not_applied
status                           = queued
reconciliation_required          = false
active_sync                      = true
```

The next provider attempt receives a new attempt UUID and becomes the current
attempt only when prepared. The earlier uncertain attempt remains unchanged.

## 4. Append-only history tables

### 4.1 `integration_sync_attempts`

This table remains append-only and records one completed provider attempt. It
must retain the task foreign key, attempt number, worker identity, phase and
phase timestamps, immutable provider outcome, sanitized errors, and creation
and completion timestamps.

Constraints include:

- `UNIQUE (integration_sync_task_id, attempt_number)`;
- `phase IN ('prepared', 'started')`;
- `started_at IS NOT NULL` when phase is `started`;
- `completed_at IS NOT NULL` for a history row;
- `not_attempted` allowed only for a prepared attempt proven never issued;
- bounded error fields; and
- no update or delete path for history rows.

### 4.2 `integration_sync_reconciliations`

This append-only table records each Admin conclusion:

- `id uuid PRIMARY KEY`;
- `integration_sync_task_id uuid NOT NULL REFERENCES integration_sync_tasks(id) ON DELETE RESTRICT`;
- `integration_sync_attempt_id uuid NOT NULL REFERENCES integration_sync_attempts(id) ON DELETE RESTRICT`;
- `admin_profile_id uuid NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT`;
- `outcome text NOT NULL`;
- sanitized bounded evidence summary/reference;
- previous and resulting task status;
- previous and resulting `reconciliation_required` values;
- `created_at timestamptz NOT NULL`.

Indexes remain on task/time, attempt/time, outcome/time, and Admin/time. No
unique constraint may prevent repeated historical decisions for an unresolved
attempt.

History rows are inserted only through trusted worker or Admin RPCs and cannot
be updated or deleted by runtime identities. Restrictive foreign keys preserve
the evidence chain. Retention must preserve unresolved attempt and
reconciliation history for the parent task’s audit period.

## 5. Reconciliation eligibility and transitions

### 5.1 Eligibility

The ordinary `reconcile_integration_sync_task` RPC may run only when:

- the task is `status = 'failed'`;
- `current_attempt_outcome = 'uncertain'`;
- `reconciliation_required = true`;
- `active_sync = true`;
- the referenced current attempt exists and is immutable `uncertain`; and
- the actor is an authorized active Admin through the application-server
  boundary.

An unresolved task may receive another ordinary reconciliation decision. A
task that was `confirmed_applied` or `confirmed_not_applied` may not be
reopened by the ordinary reconciliation RPC because its reconciliation flag is
false and its current state is no longer eligible.

If a new provider attempt later becomes uncertain, it creates a new eligible
reconciliation case linked to that new attempt.

### 5.2 `confirmed_applied`

This conclusion is allowed only through one of two sufficient evidence paths.

**Row evidence path:** exactly one row in the approved spreadsheet/tab has the
hidden `application_id`, and that row’s approved visible values and destination
identity match the immutable task snapshots. Zero or multiple matching rows
are insufficient.

**Provider-reference path:** the provider supplies a reliable operation
reference that conclusively identifies the exact task/attempt, approved
spreadsheet/tab, and applied snapshot. The provider reference must establish
that one write was applied, and the adapter must verify that no duplicate
managed row exists for the hidden `application_id`.

In either path, the reconciliation service must verify spreadsheet ID, tab/gid
and destination identity against the immutable destination snapshot. A cached
`destination_row_key` is only accepted after this verification.

Transition:

```text
last_reconciliation_outcome = confirmed_applied
reconciliation_required     = false
status                      = synced
synced_at                   = current timestamp
active_sync                 = false
```

The original attempt remains `provider_outcome='uncertain'` permanently. No
new provider attempt is created.

### 5.3 `confirmed_not_applied`

This conclusion requires provider evidence or a documented adapter guarantee
that the original write was not applied. An absent row after a timeout alone
does not qualify.

Transition:

```text
last_reconciliation_outcome = confirmed_not_applied
reconciliation_required     = false
status                      = queued
active_sync                 = true
```

The original task idempotency key is retained because the approved logical
operation and snapshots are unchanged. The next external attempt receives a
new attempt UUID and attempt number. The earlier attempt remains uncertain in
history, while the reconciliation record explains why retry became safe.

### 5.4 `unresolved`

Use `unresolved` when evidence is insufficient, multiple rows exist, a row’s
contents do not match, or provider application cannot be established.

Transition:

```text
last_reconciliation_outcome = unresolved
reconciliation_required     = true
status                      = failed
active_sync                 = true
```

No automatic retry, append, active-lock release, or new provider attempt is
permitted. A later Admin decision creates another append-only reconciliation
record and may transition only if it satisfies the evidence requirements.

### 5.5 Exceptional correction

If an already successfully reconciled task requires correction, the ordinary
reconciliation RPC must reject the request. A separately authorized
`correct_integration_sync_reconciliation` operation may be proposed for rare
administrative correction, requiring elevated Admin authorization, explicit
reason/evidence, and a new append-only correction record. It must never update
or delete the original attempt or reconciliation rows, and its permission and
audit design requires separate approval.

## 6. Worker fencing and crash recovery

Every worker mutation validates task ID, worker identity, matching claim token,
and an unexpired lease before calculating a transition and again in the final
update predicate. This includes lease renewal, provider preparation/start,
completion, retry, permanent failure, and uncertain-outcome recording.

If phase is `prepared` when the lease expires, the system may record
`not_attempted` only when the controlled sequence proves the provider request
was never authorized or issued, then safely requeue with bounded backoff.

If phase is `started`, or if the provider response is lost or timed out, the
attempt is `uncertain`; it must retain active ownership and require Admin
reconciliation. It cannot be classified as `not_attempted`.

## 7. Constraints, RPCs, and permissions

Migration 0009 must enforce:

- pending/rejected → `status NULL`, no snapshot, `active_sync=false`;
- approved → complete immutable snapshots and queued status;
- only one active task per `(integration_key, destination_id, entity_id)`;
- current attempt and task references remain consistent;
- immutable attempt and reconciliation history;
- reconciliation eligibility only for failed, uncertain, active tasks;
- `confirmed_applied` only to synced/released ownership;
- `confirmed_not_applied` only to queued/retained ownership;
- `unresolved` only to failed/retained ownership; and
- new attempt UUID/number for each retry.

Required RPC responsibilities remain:

- worker: claim, renew, prepare, start, complete, retry, fail, and mark
  uncertain, all fenced by token and lease;
- Admin application server: request, approve, reject, and reconcile; and
- no externally callable enqueue operation.

All functions use `SECURITY DEFINER`, `SET search_path = ''`, fully qualified
references, and explicit grants. Browser roles have no privileged execution;
n8n receives no `service_role`; the application server is the trusted
server-side holder; and `postgres` is administrative only.

## 8. Remaining implementation prerequisites

1. Approve the distinct task outcome fields and reconciliation state model.
2. Confirm provider evidence/adapter guarantees for both evidence paths.
3. Confirm append ordering for attempt and reconciliation rows around crashes.
4. Confirm production worker endpoint or a separately provisioned worker role.
5. Confirm destination snapshot fields and duplicate-row detection behavior.
6. Approve any exceptional correction operation separately.
7. Confirm retention and audit handling without changing migration 0007 actor
   types or action whitelist.

## 9. Status and guardrails

This document is **APPROVED — integration contract baseline**.

Do not modify v1.7 through v1.7.7, create migration 0009, write or execute
SQL, connect to Supabase, modify unrelated files, stage changes, or commit
changes based solely on this document.

