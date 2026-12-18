# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7.4  
**Status:** **PROPOSED --- NOT YET APPROVED**  
**Supersedes:** conflicting provisions of v1.7, v1.7.1, v1.7.2, and v1.7.3 only after explicit approval  
**Baseline documents:** `n8n_Integration_Contract_v1.7.md`, `n8n_Integration_Contract_v1.7.1.md`, `n8n_Integration_Contract_v1.7.2.md`, and `n8n_Integration_Contract_v1.7.3.md`  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## 1. Purpose and unchanged architecture

This document corrects the remaining v1.7.3 issues. Earlier contract versions
remain unchanged. Their requirements remain in force unless expressly
replaced here.

This is documentation only. It does not create migration 0009, modify
migrations 0001--0008, execute SQL, connect to Supabase, or approve provider
configuration.

The following remain unchanged:

- Supabase is authoritative.
- n8n is a worker/orchestration layer.
- Google Sheets synchronization is separate from CV screening and assessment.
- Email is a separate workflow.
- Migration 0008 `processing_jobs` uses `claim_token` fencing and is not
  reused for Sheets tasks.
- Migration 0007 retains only `user` and `system` audit actor types.
- The migration sequence is 0007, 0008, 0009, 0010, 0011, 0012.
- The approved payload allowlist and hidden `application_id` remain unchanged.

## 2. Verified `agency_settings` reference

Migration 0002 defines:

```text
public.agency_settings.id uuid NOT NULL DEFAULT gen_random_uuid()
PRIMARY KEY (id)
```

It also defines `singleton_key text NOT NULL DEFAULT 'agency'`, with a unique
constraint and a check requiring `singleton_key = 'agency'`. Other columns
include agency name, branding, contact details, timezone, CV size default,
AI provider, and timestamps.

Therefore, a proposed destination registry may correctly reference:

```text
integration_destinations.agency_settings_id
  REFERENCES public.agency_settings(id)
```

This is a proposed new relationship, not an existing integration table. The
existing schema has one agency settings row per deployment, no `agency_id` on
applications, and no destination registry. Cross-agency isolation currently
comes from separate Supabase projects, as documented by the architecture.

## 3. Corrected approval and operational states

`integration_sync_tasks` has separate `approval_status`, nullable operational
`status`, and `active_sync` fields.

| Approval | Status | Active | Snapshot | Meaning |
|---|---|---:|---|---|
| `pending` | `NULL` | false | absent | Awaiting Admin decision |
| `rejected` | `NULL` | false | absent | Retained request/rejection history |
| `approved` | `queued` | true | complete | Eligible for worker claim |
| `approved` | `processing` | true | complete | Claimed with valid lease/token |
| `approved` | `failed` | true | complete | Retryable confirmed failure or unresolved outcome |
| `approved` | `synced` | false | complete | Historical confirmed success |
| `approved` | `failed` | false | complete | Confirmed permanent/exhausted failure |

Recommended state constraints:

- `status IS NULL` exactly when approval is pending or rejected;
- non-NULL status requires approval;
- pending/rejected require `active_sync = false` and no snapshot;
- approved requires complete payload, version, hash, approval actor, and time;
- only approved queued rows may be claimed;
- uncertain rows have `status = 'failed'`,
  `provider_outcome = 'uncertain'`, `reconciliation_required = true`, and
  `active_sync = true`;
- synced rows have confirmed success, `synced_at`, and `active_sync = false`;
- processing rows have a worker, lease, and claim token;
- all non-processing rows clear lease and claim-token fields; and
- only authorized RPCs can perform transitions.

## 4. Destination registry and stable destination identity

### 4.1 Proposed registry

Migration 0009 should introduce an explicit, deployment-scoped
`integration_destinations` registry with at least:

- `id uuid PRIMARY KEY`;
- `agency_settings_id uuid NOT NULL REFERENCES public.agency_settings(id)`;
- `integration_key`, initially `google_sheets`;
- immutable `destination_key`;
- spreadsheet/tab provider references;
- active/configured state; and
- timestamps.

The registry must enforce uniqueness of destination key within the agency
settings row. Secrets remain in the approved server/n8n credential store, not
ordinary database fields.

### 4.2 Task references

`integration_sync_tasks` should reference the registry with:

```text
destination_id uuid NOT NULL
  REFERENCES public.integration_destinations(id)
  ON DELETE RESTRICT
```

`destination_key` may be retained as an immutable denormalized snapshot for
display/history, but it must not be the authoritative destination identity.
If retained, a trigger must reject changes after task creation and RPCs must
verify it equals the registry row’s current immutable key.

### 4.3 Active-operation uniqueness

Use the stable destination registry ID rather than a mutable destination key:

```text
UNIQUE (integration_key, destination_id, entity_id)
WHERE active_sync = true
```

This prevents duplicate initial appends when no provider row locator exists and
prevents concurrent updates for the same application/destination. Historical
synced tasks have `active_sync = false`, so later approved synchronization,
reassessment, and resynchronization remain possible.

A non-unique lookup index may still cover
`(integration_key, destination_id, destination_row_key)` for provider-locator
search. It must not replace the active-operation lock.

## 5. Explicit uncertain-outcome RPC

Add the worker RPC:

```text
mark_integration_sync_outcome_uncertain(
  p_task_id uuid,
  p_worker_id text,
  p_claim_token uuid,
  p_error_code text,
  p_error_summary text
)
```

The RPC must, in one guarded transaction:

- load the task by ID;
- verify `status = 'processing'`;
- verify `locked_by = p_worker_id`;
- verify `claim_token = p_claim_token`;
- verify `lease_expires_at > pg_catalog.clock_timestamp()`;
- sanitize and bound the error fields;
- set `provider_outcome = 'uncertain'`;
- set `reconciliation_required = true`;
- set operational `status = 'failed'`;
- retain `active_sync = true`;
- clear `locked_at`, `locked_by`, `lease_expires_at`, and `claim_token`; and
- prevent normal claim, retry, replacement append, or active-lock release.

The active operation remains locked by `active_sync`, not by the worker lease.
Only the Admin reconciliation RPC may resolve it.

## 6. Complete worker fencing matrix

Every worker mutation must verify all of the following before changing state:

1. task ID identifies the intended task;
2. worker identity matches the current owner;
3. supplied claim token matches the stored claim token; and
4. lease is non-NULL and strictly later than
   `pg_catalog.clock_timestamp()`.

This applies to every worker mutation:

| RPC | Required fencing | Allowed result |
|---|---|---|
| `renew_integration_sync_task_lease` | ID, worker, token, unexpired lease | Extends lease only |
| `complete_integration_sync_task` | ID, worker, token, unexpired lease | Confirmed success → synced; clears active ownership |
| `retry_integration_sync_task` | ID, worker, token, unexpired lease | Confirmed failure → queued/retry schedule; retains active ownership |
| `fail_integration_sync_task` | ID, worker, token, unexpired lease | Confirmed permanent/exhausted failure; releases ownership only when safe |
| `mark_integration_sync_outcome_uncertain` | ID, worker, token, unexpired lease | Uncertain → failed/reconciliation-required; retains active ownership |

Each RPC must verify the predicates both before calculating the transition and
in the final `UPDATE` predicate. A stale worker must never complete, retry,
fail, record uncertainty, or release a task after losing its claim.

Lease recovery may recover ordinary expired `processing` tasks, but it must
not convert an uncertain task into a normal retry.

## 7. Uncertain-outcome reconciliation

An uncertain outcome includes a timeout, lost response, worker crash, or
connection failure after the provider may have accepted an append/update. It
is not a confirmed failure.

The authorized Admin reconciliation operation must:

1. load the immutable approved snapshot;
2. search the spreadsheet/tab using hidden `application_id`;
3. handle zero, one, or multiple matching rows;
4. for exactly one row, verify application ID and all approved snapshot values;
5. mark the task synced only after exact verified success; and
6. release `active_sync` only through the guarded reconciliation decision.

If no row exists, retry/append is safe only when the provider confirms the
original operation was not applied or the adapter supplies a verified no-apply
guarantee. A missing row after timeout alone is insufficient.

If multiple rows exist or the row contents do not match, retain active
ownership and require Admin reconciliation. Never append a replacement merely
because an API response timed out.

## 8. Application-server and n8n execution permissions

### 8.1 Application server

The application server authenticates the user session, derives the actor
profile UUID from the authenticated subject, and verifies the required role
and active state. The client cannot select an arbitrary actor UUID.

The RPC rechecks the profile’s role and active state, but does not independently
authenticate the user. The trusted identity binding is the application
server’s authenticated session boundary.

The application server may invoke request, approval, rejection, and Admin
reconciliation operations through server-only code.

### 8.2 n8n worker

n8n may invoke only allowlisted worker operations. It must not receive the
application server’s privileged credential or execute Admin RPCs.

The repository verifies only `service_role` grants for migration-0008 worker
RPCs. It does not verify a separate custom Postgres/API role. If direct
n8n-to-Supabase access is required, a dedicated least-privilege worker
identity must be provisioned and verified before implementation.

Until then, the application server is the only component holding the
Supabase service-role credential. A server-side worker endpoint may receive
n8n requests and forward only an allowlisted worker operation.

### 8.3 Worker endpoint secret

`N8N_WEBHOOK_SECRET` is not literally server-only if n8n must send it. It is a
shared server-to-server secret held in:

- the trusted application server’s environment; and
- n8n’s credential manager.

It must never be exposed to browser code, `NEXT_PUBLIC_*` variables, ordinary
client responses, logs, or dashboard payloads.

The worker endpoint must:

- authenticate the shared secret and use constant-time comparison;
- accept only a fixed allowlist of worker operations;
- validate each operation’s typed input;
- bind worker identity to the server-side credential or configured worker;
- reject request, approval, rejection, and Admin reconciliation operations;
- never forward an arbitrary RPC/function name; and
- return sanitized errors without secrets, signed URLs, or CV contents.

`postgres` remains an administrative/migration identity, not a production
worker credential.

## 9. Agency ownership checks

The current one-agency-per-Supabase-project architecture means an application
belongs to the deployment’s agency. It does not provide row-level multi-tenant
isolation because applications have no `agency_id`.

The proposed destination registry references the actual migration-0002 key:

```text
agency_settings_id REFERENCES public.agency_settings(id)
```

Request and approval RPCs must load the deployment’s singleton
`agency_settings` row and verify that the destination registry row is active
and references that same row. They must also verify the application exists in
the current deployment and that the actor is an active profile in that
deployment.

This prevents cross-deployment/cross-agency destination use under the current
architecture. A future shared multi-agency database would require
`agency_id`/tenant foreign keys on applications, profiles, jobs, and
destinations plus RLS; migration 0001--0008 do not provide that prerequisite.

## 10. Required migration-0009 objects

Migration 0009 should include:

- `integration_destinations` with UUID primary key and
  `agency_settings_id` foreign key to `agency_settings(id)`;
- `integration_sync_tasks` with nullable status for pending/rejected rows;
- exact payload allowlist and immutable snapshot/hash fields;
- `destination_id` foreign key and immutable destination-key snapshot if
  retained;
- `active_sync` partial unique index on
  `(integration_key, destination_id, entity_id)`;
- unique operation-specific `idempotency_key`;
- non-unique provider-row lookup index;
- eligible-task, entity-history, approval, and expired-lease indexes;
- snapshot/state/destination immutability trigger(s);
- `updated_at` trigger using `public.set_updated_at()`; and
- RLS/direct-privilege configuration consistent with the approved execution
  boundary.

Required RPCs include:

- `request_integration_sync`;
- `approve_integration_sync`;
- `reject_integration_sync`;
- `enqueue_integration_sync_task`;
- `claim_integration_sync_tasks`;
- `renew_integration_sync_task_lease`;
- `complete_integration_sync_task`;
- `retry_integration_sync_task`;
- `fail_integration_sync_task`;
- `mark_integration_sync_outcome_uncertain`; and
- `reconcile_integration_sync_task`.

All `SECURITY DEFINER` functions use `SET search_path = ''` and fully
qualified references. Direct table privileges are revoked from `PUBLIC`,
`anon`, `authenticated`, and unapproved worker identities.

## 11. Remaining technical prerequisites

1. Provision and verify a separate n8n worker identity, or implement and test
   the server-side worker endpoint boundary before granting worker access.
2. Confirm application-server session/profile binding before browser-facing
   Admin operations are exposed.
3. Approve the new destination registry and its deployment-scoped ownership
   rules.
4. Confirm the `agency_settings` singleton is created during onboarding before
   destination approval is possible.
5. Confirm provider spreadsheet/tab references and credential storage.
6. Confirm the exact worker RPC grants in the target Supabase deployment;
   custom-role support is not verified in this repository.
7. Confirm Admin reconciliation and audit handling without changing migration
   0007 actor types or action whitelist.

## 12. Status and guardrails

This document is **PROPOSED --- NOT YET APPROVED**.

Do not modify v1.7, v1.7.1, v1.7.2, or v1.7.3; create migration 0009;
execute SQL; connect to Supabase; modify unrelated files; stage changes; or
commit changes based solely on this document.

