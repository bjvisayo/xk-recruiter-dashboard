# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7.3  
**Status:** **PROPOSED --- NOT YET APPROVED**  
**Supersedes:** conflicting provisions of v1.7, v1.7.1, and v1.7.2 only after explicit approval  
**Baseline documents:** `n8n_Integration_Contract_v1.7.md`, `n8n_Integration_Contract_v1.7.1.md`, and `n8n_Integration_Contract_v1.7.2.md`  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## 1. Purpose and document relationship

This document corrects the remaining v1.7.2 issues concerning approval state,
execution permissions, and agency/destination ownership. Earlier documents
remain unchanged. Their provisions remain in force unless expressly replaced
here.

This is documentation only. It does not create migration 0009, modify
migrations 0001--0008, execute SQL, connect to Supabase, or approve provider
configuration.

The existing architecture remains unchanged:

- Supabase is the source of truth.
- n8n is a worker/orchestration layer.
- Google Sheets is secondary and separate from CV screening and assessment.
- Email is a separate workflow.
- Migration 0008 `processing_jobs` and `claim_token` fencing remain unchanged.
- Migration 0007 actor types remain `user` and `system`.
- The migration order remains 0007, 0008, 0009, 0010, 0011, 0012.

## 2. Verified existing agency and execution boundaries

### 2.1 Agency structure in migrations 0001--0008

Migration 0002 defines `profiles`, keyed by `auth.users(id)`, with role
`admin` or `recruiter` and `is_active`; and `agency_settings`, with a fixed
singleton key `agency`. It defines no RLS or authentication configuration.

The architecture documentation states that one agency is deployed per
Supabase project. Cross-agency isolation is provided by separate Supabase
projects, not by a shared tenant schema. `applications`, `jobs`, candidates,
and other domain tables have no `agency_id` column in migrations 0001--0008.

Therefore, an application belongs to the agency by deployment boundary: it
exists in that agency’s isolated Supabase project. This is not a row-level
multi-tenant guarantee. A future shared deployment requires explicit tenant
identifiers and a separate security review.

There is no implemented integration destination registry or Google Sheets
configuration table in migrations 0001--0008. `agency_settings` contains
branding/default settings, not a spreadsheet, tab, or provider row mapping.

### 2.2 Existing execution permissions

Migration 0008 revokes direct table access and grants its queue RPCs to
`service_role`. The repository exposes only a placeholder server-only
`SUPABASE_SERVICE_ROLE_KEY`; it does not verify a separate n8n database role,
custom Postgres role, or provider-specific database credential.

The environment documentation places the service-role key in trusted
server-side operations and Google Sheets/n8n provider credentials in n8n’s
credential manager. It does not establish that n8n may safely receive the
Supabase service-role key.

`postgres` is an administrative/migration identity, not an ordinary production
worker credential.

## 3. Corrected approval and operational state model

### 3.1 Fields

`integration_sync_tasks` uses separate fields:

- `approval_status`: `pending`, `approved`, or `rejected`;
- operational `status`: nullable `queued`, `processing`, `synced`, or
  `failed`; and
- `active_sync`: boolean ownership marker.

Operational `status` is NULL until an approved request becomes eligible for
processing. Pending and rejected requests do not represent queue work.

### 3.2 Valid combinations

| `approval_status` | `status` | `active_sync` | Snapshot | Meaning |
|---|---|---:|---|---|
| `pending` | `NULL` | false | absent | Recruiter request awaiting Admin decision |
| `rejected` | `NULL` | false | absent | Retained request/rejection history; never claimable |
| `approved` | `queued` | true | complete | Approved operation eligible for processing |
| `approved` | `processing` | true | complete | Claimed by one worker with valid lease/token |
| `approved` | `failed` | true | complete | Retryable confirmed failure retaining ownership |
| `approved` | `failed` | true | complete | Uncertain outcome requiring reconciliation |
| `approved` | `synced` | false | complete | Historical successful operation |
| `approved` | `failed` | false | complete | Confirmed permanent/exhausted failure |

The two `approved/failed` rows differ by `provider_outcome` and
`reconciliation_required`, defined below.

### 3.3 Required database constraints

Migration 0009 must make invalid combinations impossible:

- `status IS NULL` if and only if `approval_status IN ('pending', 'rejected')`;
- `status IS NOT NULL` requires `approval_status = 'approved'`;
- pending and rejected require `active_sync = false`;
- pending and rejected require NULL payload, payload version, payload hash,
  snapshot timestamp, approval actor, and approval timestamp;
- approved requires a complete payload snapshot and approval metadata;
- `status = 'queued'` requires `active_sync = true`;
- `status = 'processing'` requires `active_sync = true`, lease fields, and a
  non-NULL `claim_token`;
- retryable or uncertain approved failures retain `active_sync = true`;
- `status = 'synced'` requires `active_sync = false`,
  `provider_outcome = 'confirmed_success'`, and non-NULL `synced_at`;
- released permanent failure requires confirmed failure and no unresolved
  reconciliation requirement;
- non-processing states clear worker lease fields and claim token; and
- only guarded RPCs may transition rows between these states.

Pending and rejected requests are never claimable because the claim RPC must
require both `approval_status = 'approved'` and `status = 'queued'`.

Approval atomically creates the complete immutable snapshot, sets
`approval_status = 'approved'`, sets `status = 'queued'`, and acquires
`active_sync = true` under the active-operation uniqueness constraint.

## 4. Separate application-server and n8n execution permissions

### 4.1 Required separation

n8n must not receive the application server’s privileged credential and must
not be able to execute request, approval, rejection, or Admin reconciliation
RPCs.

n8n’s permitted database capability is limited to worker operations: claim
approved queued tasks, renew its own leases, complete tasks after confirmed
provider success, retry confirmed failures, and record confirmed permanent
failures. It must not approve requests, reject requests, create Admin
snapshots, or release uncertain active operations.

The application server is the trusted boundary for request, approval,
rejection, and Admin reconciliation operations.

### 4.2 What the repository verifies

The repository verifies only that migration 0008 grants queue RPCs to
`service_role`, revokes direct table access, and documents
`SUPABASE_SERVICE_ROLE_KEY` as server-only.

It does **not** verify a separate custom database role for n8n, a separate
Supabase API key with function-level privileges, or deployed role mapping.
The contract must not claim that such a capability already exists.

### 4.3 Viable secure execution boundary

Until a separately provisioned database role is verified, the application
server should be the only component holding the Supabase service-role
credential:

1. The application server authenticates the user session.
2. It derives the actor profile UUID from the authenticated subject; the
   client cannot select an arbitrary actor UUID.
3. It verifies the required role and active state before invoking a privileged
   RPC.
4. It invokes request, approval, rejection, and reconciliation through
   server-only code.
5. n8n calls a distinct server-side worker boundary authenticated with the
   server-only `N8N_WEBHOOK_SECRET`, or another separately provisioned worker
   credential.
6. That worker boundary exposes only worker operations and never forwards
   Admin RPC requests from n8n.

This is a server-side capability boundary, not a claim that the RPC
independently authenticates the user. The RPC rechecks the supplied profile’s
role and `is_active` state, but the application server binds that profile UUID
to the authenticated session.

If direct n8n-to-Supabase RPC access is required, a separate least-privilege
database/API role must first be provisioned and verified. The current
repository does not establish that role.

### 4.4 `postgres` and grants

`postgres` is an administrative/migration identity. It must not be used as an
ordinary n8n worker credential or application-server runtime credential.

Proposed migration-0009 grants are:

- worker RPCs to a verified n8n worker identity only;
- request/approval/rejection/reconciliation RPCs to the trusted application
  server boundary only;
- no approval RPC execution to the browser’s `authenticated` role before the
  final migration-0012 authorization model is implemented and tested; and
- no direct table privileges to `PUBLIC`, `anon`, `authenticated`, or the
  worker identity.

Using the same `service_role` identity for n8n and Admin operations is not
acceptable if it permits n8n to call Admin RPCs. The service-role key must
remain application-server-only unless verified function-level separation is
available.

## 5. Agency and destination ownership

### 5.1 Current one-agency deployment boundary

In the implemented schema, an application is associated with its agency by
being stored in that agency’s isolated Supabase project. The singleton
`agency_settings` row identifies the deployment’s agency configuration.

There is no `agency_id` on `applications` and no existing destination table.
Consequently, the current schema cannot support row-level cross-agency
comparison inside a shared database.

For the one-agency-per-deployment model, migration 0009 must add a proposed
destination registry rather than treating a free-form `destination_key` as
proof of ownership.

### 5.2 Proposed destination registry prerequisite

The migration-0009 design should include an `integration_destinations`
registry, or an equivalent approved structure, with at least:

- destination ID;
- `agency_settings_id uuid NOT NULL REFERENCES public.agency_settings(id)`;
- integration key restricted initially to `google_sheets`;
- destination key;
- spreadsheet and tab/provider configuration references, without secrets in
  ordinary fields;
- active/configured state; and
- timestamps.

The registry must enforce destination-key uniqueness within its agency
settings row. The one-agency singleton means every valid application in the
deployment and every active destination in that deployment resolve to the
same agency boundary.

This registry is a proposed new structure, not an existing table. Migrations
0001--0008 do not provide it.

### 5.3 Request and approval checks

`request_integration_sync` and `approve_integration_sync` must:

1. load the application and confirm it exists in the current deployment;
2. load the destination registry row by destination ID/key;
3. confirm the destination is active and belongs to the deployment’s
   `agency_settings` singleton;
4. confirm the actor belongs to the same deployment and has the required
   active role;
5. reject missing, inactive, or mismatched destination configuration; and
6. create or approve no task when the agency ownership check fails.

The task should reference the destination registry identity, not only free
text. A denormalized destination key may remain for stable history display,
but RPCs must validate it against the registry.

### 5.4 Shared multi-tenant limitation

If multiple agencies later share one Supabase project, `applications`,
`profiles`, jobs, and destinations require explicit tenant/agency foreign keys
and RLS policies. The current schema cannot safely provide that model.

## 6. Preserved synchronization requirements

The following v1.7.2 rules remain unchanged:

- The active-operation unique index is on
  `(integration_key, destination_key, entity_id)` where `active_sync = true`.
- Historical synced tasks have `active_sync = false` and do not block later
  approved operations.
- `application_id` is the hidden durable Sheets matching identity.
- `destination_row_key` is only a cached provider row locator.
- Rows are re-found using hidden `application_id` before updates.
- Zero, one, or multiple matching rows follow v1.7.2 reconciliation rules.
- Uncertain results retain active ownership and cannot trigger replacement
  append or normal retry.
- Approved snapshot fields are immutable.
- Retryable confirmed failures retain active ownership and use bounded
  deterministic backoff.
- Idempotency keys identify individual synchronization operations.
- The payload allowlist remains the ten visible columns plus hidden
  `application_id`:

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

- Migration 0007’s `user` and `system` audit actor types are unchanged.

## 7. Migration-0009 object responsibilities

### 7.1 Table and constraints

`integration_sync_tasks` requires nullable operational `status` for pending
and rejected requests; approval, provider-outcome, reconciliation, and
`active_sync` invariants from section 3; immutable approved snapshots;
restrictive application and destination-registry foreign keys; operation-
specific unique idempotency keys; the partial active-operation index;
destination-row lookup; eligible-task and expired-lease indexes; bounded
errors/attempts/leases; and an `updated_at` trigger using the existing helper.

### 7.2 Trigger responsibilities

The snapshot immutability trigger rejects approved snapshot, approval, entity,
destination ownership, and idempotency changes. A state-shape trigger may
enforce the NULL/queued/processing/synced/failed combinations. Internal
trigger functions receive no direct client execution privilege.

### 7.3 RPC responsibilities

- `request_integration_sync`: application-server boundary only; creates a
  pending status-NULL request after ownership checks.
- `approve_integration_sync`: application-server boundary only; rechecks Admin
  role/active state, destination ownership, active-operation uniqueness,
  allowlist, hash, and approval transition.
- `reject_integration_sync`: application-server boundary only; records
  rejection and leaves status NULL/active false.
- `enqueue_integration_sync_task`: approved requests only; sets status queued
  under the active-operation lock.
- `claim_integration_sync_tasks`: worker-only; uses `FOR UPDATE SKIP LOCKED`
  and creates a `claim_token` lease.
- `renew_integration_sync_task_lease`: worker-only; requires worker identity,
  task ID, and matching unexpired claim token.
- `complete_integration_sync_task`: worker-only; requires confirmed provider
  success and releases active ownership.
- `retry_integration_sync_task`: worker-only for confirmed failures; retains
  ownership and schedules bounded retry.
- `fail_integration_sync_task`: worker-only for confirmed permanent/exhausted
  failures; releases ownership only when reconciliation is not required.
- `reconcile_integration_sync_task`: application-server/Admin boundary only;
  resolves uncertain outcomes and is the normal path to release uncertain
  ownership.

Every `SECURITY DEFINER` function uses `SET search_path = ''` and fully
qualified references. No RPC may infer Admin authority from an untrusted actor
UUID alone.

## 8. Remaining technical prerequisites

1. Provision and verify either a dedicated n8n worker database/API identity or
   the server-side worker boundary that prevents n8n from reaching Admin RPCs.
2. Define how the application server authenticates sessions and binds them to
   profile UUIDs before migration 0012 is complete.
3. Approve the `integration_destinations` registry or another explicit
   deployment-scoped ownership structure.
4. Confirm the `agency_settings` singleton lifecycle when onboarding has not
   created its row.
5. Confirm provider spreadsheet/tab references and secret storage without
   placing credentials in ordinary settings.
6. Confirm whether migration 0009 may add the destination registry or whether
   it requires a separate migration without changing the approved sequence.
7. Confirm exact worker and application-server grants; custom-role support is
   not verified in the repository.
8. Confirm Admin reconciliation handling without changing migration 0007’s
   actor types or action whitelist.

## 9. Status and guardrails

This document is **PROPOSED --- NOT YET APPROVED**.

Do not modify v1.7, v1.7.1, or v1.7.2; create migration 0009; execute SQL;
connect to Supabase; modify unrelated files; stage changes; or commit changes
based solely on this document.

