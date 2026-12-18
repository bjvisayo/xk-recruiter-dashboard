# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7.1  
**Status:** **PROPOSED --- NOT YET APPROVED**  
**Supersedes:** conflicting provisions of v1.7 only after explicit approval  
**Baseline:** `docs/XK_Recruiter_Dashboard_n8n_Integration_Contract_v1.7.md`  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## 1. Purpose and document relationship

This document corrects five design findings in the proposed v1.7 contract.
All v1.7 provisions remain in force unless this document expressly replaces
them. Where this document conflicts with v1.7, this document is the proposed
correction.

v1.7 remains completely unchanged. This document is not an implementation
authorization and must not be used to create migration 0009 until the
decisions in section 8 are approved.

The corrections preserve the agreed architecture:

- Supabase remains authoritative.
- Google Sheets remains a secondary destination.
- Sheets synchronization remains separate from CV screening and assessment.
- Email remains a separate workflow.
- AI recommendations do not change recruitment status.
- Migration order and migration purposes remain unchanged.

## 2. Correction 1 --- pending requests do not require a snapshot

### 2.1 Design

A recruiter may create a pending synchronization request before an approved
payload snapshot exists. At request time, the record contains the application,
requester, requested destination, and approval state, but no processable
snapshot.

The snapshot becomes mandatory only during Admin approval. Approval must build
and validate the complete allowlisted payload from authoritative Supabase
data, compute its version and hash, and store the snapshot atomically with the
approval decision.

Recommended state shape:

```text
approval_status: pending | approved | rejected
status: queued | processing | synced | failed
```

Only `approval_status = 'approved'` tasks can be queued or claimed. A pending
request is therefore representable without weakening worker safety.

### 2.2 Database changes

The following fields must be nullable before approval and mandatory after
approval:

- `payload`
- `payload_version`
- `payload_hash`
- `snapshot_created_at`
- `approved_by`
- `approved_at`

The table constraints should enforce the state relationship:

- `approval_status = 'pending'` permits NULL snapshot fields;
- `approval_status = 'rejected'` has no processable snapshot;
- `approval_status = 'approved'` requires all snapshot fields and approval
  identity/time;
- `status IN ('queued', 'processing', 'synced')` requires approved state;
- a rejected request cannot be claimed or marked synced.

The request RPC creates only the pending request. The Admin approval RPC must
lock the request, derive the payload, validate the exact allowlist, compute the
hash, and set the approval/snapshot fields in one transaction.

### 2.3 Architectural preservation

This preserves recruiter-request flexibility while ensuring that n8n never
processes incomplete or unapproved data. Approval remains the point at which
the immutable external-side-effect snapshot is created.

## 3. Correction 2 --- historical tasks may target the same Sheets row

### 3.1 Design

The prior v1.7 uniqueness rule on
`(integration_key, destination_key, destination_row_key)` for all rows would
prevent a later approved update from targeting the same application row. A
completed synchronization task is historical evidence and must not block a
legitimate later synchronization.

The corrected rule permits multiple historical tasks for the same destination
row, but permits only one active task to own that row at a time.

Add:

```text
active_sync boolean NOT NULL DEFAULT false
```

The RPC state machine controls this flag:

- set `true` when an approved operation becomes queueable;
- retain `true` through processing and retryable failure;
- set `false` when the operation is successfully synced, permanently failed,
  rejected, or superseded;
- never allow a stale worker to clear or set it without a valid claim token.

### 3.2 Database changes

Replace the unconditional destination-row uniqueness rule with a partial
unique index equivalent to:

```text
UNIQUE (integration_key, destination_key, destination_row_key)
WHERE active_sync = true
  AND destination_row_key IS NOT NULL
```

The index must not include historical `synced` rows whose `active_sync` value
is false. The idempotency key remains unconditionally unique because it
identifies one logical synchronization operation.

The approval/enqueue RPC must handle an existing active task atomically. It
must either reject the new request as already active or explicitly supersede
the old active task through a guarded operation. It must not rely on a
check-then-insert sequence.

### 3.3 Architectural preservation

This preserves duplicate prevention and concurrent-update serialization while
allowing a later approved snapshot, reassessment, or manual resynchronization
to update the same application row after the prior operation has reached a
terminal state.

## 4. Correction 3 --- approved snapshots are immutable in the database

### 4.1 Design

Application code and n8n must not be trusted to preserve an approved snapshot.
Migration 0009 should enforce immutability at the database boundary.

An approved snapshot includes:

- `payload`;
- `payload_version`;
- `payload_hash`;
- `snapshot_created_at`;
- `entity_type` and `entity_id`;
- `integration_key` and `destination_key`;
- `requested_by`, `requested_at`, `approved_by`, and `approved_at`; and
- the approval decision that made the snapshot processable.

Operational fields remain mutable through guarded RPCs: status, retry timing,
sanitized errors, lease ownership, claim token, destination row reference,
and `updated_at`.

### 4.2 Database changes

Create a `BEFORE UPDATE` trigger such as
`integration_sync_tasks_guard_snapshot_immutability()` that raises an error
when an already-approved row changes any snapshot or approval field.

The trigger must also prevent direct transitions into `approved` unless the
complete snapshot and Admin approval fields are present. The approved state
transition should occur only through the guarded Admin approval RPC.

The RPCs must use narrow update statements that change only their permitted
operational fields. In particular:

- claim/renew changes only lease and claim fields;
- retry changes only retry/error/queue fields;
- completion changes only destination row reference, synced status/time, and
  lease fields; and
- failure changes only failure/error/lease fields.

The trigger function must have its direct execution privileges revoked, as with
the internal functions in migration 0008.

### 4.3 Architectural preservation

This preserves the agreed requirement that approval creates a historical,
reproducible data snapshot while still allowing worker lifecycle updates.
It also prevents an uncertain external result from being “fixed” by mutating
the payload that was actually approved.

## 5. Correction 4 --- Admin authorization before migration 0012

### 5.1 Design

The migration sequence assigns authentication-profile enablement to migration
0012. Migration 0009 must therefore not assume that authenticated client
claims, authenticated RLS policies, or the final Admin authorization path are
already available.

Migration 0009 should establish a service-boundary authorization design:

1. Recruiter and Admin actions are initiated by the authenticated application
   server, not directly by the browser or n8n.
2. The application server authenticates the current user using the
   authentication/profile mechanism available at that deployment stage.
3. It calls the request or approval RPC through the privileged server-side
   connection and passes the actor profile UUID.
4. The `SECURITY DEFINER` RPC re-checks that actor against the existing
   `public.profiles` row: matching ID, active profile, and required role.
5. n8n receives only service-role worker access and cannot approve requests.

Until migration 0012 establishes and tests the final authenticated profile and
RLS integration, migration 0009 must not grant request or approval RPCs to
`authenticated` and must not create Admin read policies.

This is a controlled pre-0012 server-side boundary, not a claim that the
browser authorization model is complete.

### 5.2 Database changes

The request and approval RPCs must:

- accept an explicit actor profile UUID;
- validate the actor against `public.profiles`;
- require `is_active = true`;
- require role `admin` for approval/rejection;
- require the approved recruiter/requester role for request creation;
- reject missing, inactive, or mismatched actors; and
- avoid trusting arbitrary role values supplied by n8n or the client.

Grant strategy for migration 0009:

- worker queue RPCs: `service_role` and `postgres`, matching the approved
  migration-0008 pattern;
- request/approval RPCs: privileged server-side execution only until the
  migration-0012 authentication decision is implemented and tested;
- direct table privileges: revoked from `PUBLIC`, `anon`, `authenticated`,
  and `service_role`;
- Admin dashboard read policies: not created in 0009.

The final deployment must confirm whether `postgres` is an appropriate grant
recipient in addition to `service_role`; that decision remains open.

### 5.3 Architectural preservation

This keeps approval server-side and database-validated without prematurely
inventing migration-0012 authentication policies. It also preserves the
existing least-privilege pattern used by migration 0008.

## 6. Correction 5 --- application identity versus Sheets row reference

### 6.1 Distinct identities

`application_id` and `destination_row_key` are different values with different
lifecycles:

| Value | Meaning | Owner | Lifecycle |
|---|---|---|---|
| `application_id` | Stable Supabase UUID for the application | Supabase | Immutable for the application; copied into the hidden managed Sheets column |
| `destination_row_key` | Opaque reference to the actual row in the configured Google Sheet/tab | Google Sheets integration | May be unknown before first success and may change if the provider reorganizes rows |

The hidden Sheets `application_id` column is the durable business identity for
matching. `destination_row_key` is the provider-specific row locator used to
optimize or verify an update; it is not a replacement for `application_id`.

The contract must not define `destination_row_key` as the application UUID,
unless a separately approved provider adapter explicitly chooses that value as
its opaque row reference.

### 6.2 Database and RPC changes

- `entity_id` remains the Supabase `application_id` and is foreign-keyed to
  `applications(id)`.
- The approved payload must contain `application_id` equal to `entity_id`.
- `destination_row_key` is nullable for pending requests and for a newly
  approved destination whose row has not yet been created or located.
- After a confirmed external update, the completion RPC may store the provider
  row reference in `destination_row_key`.
- The completion RPC must reject a row reference that is inconsistent with the
  verified application row.
- After an uncertain API result, n8n must locate the row using the hidden
  `application_id` and approved snapshot/hash before recording a row reference.
- If no unambiguous row can be located, the task becomes failed for Admin
  reconciliation and no replacement append is authorized.

The partial active-task uniqueness index from section 3 applies to the
destination row reference only when it is non-NULL. Application history and
task lookup remain indexed by the stable `entity_id`.

### 6.3 Architectural preservation

This preserves stable application identity across reassessments and updates,
while acknowledging that a Google Sheets row reference is an external,
provider-owned locator. It prevents matching by email alone and prevents
accidental duplicate rows after uncertain provider outcomes.

## 7. Revised migration 0009 implications

The five corrections require the following changes to the v1.7 migration
0009 proposal:

- snapshot columns are nullable for pending and rejected requests;
- approval RPC creates the complete snapshot atomically;
- an `active_sync` flag or equivalent current-operation marker is required for
  partial destination-row uniqueness;
- a snapshot immutability trigger and guarded RPC updates are required;
- Admin authorization is service-boundary-only until migration 0012 is
  implemented and tested;
- `application_id` and `destination_row_key` must be separate fields with
  separate validation and lifecycle rules;
- destination row identity may be unknown at approval and must be learned only
  from a confirmed or reconciled provider result; and
- historical completed tasks remain queryable without blocking future approved
  updates.

The existing v1.7 payload allowlist remains unchanged:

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

No arbitrary JSON keys are accepted.

## 8. Additional conflicts requiring approval

These corrections expose or introduce the following decisions before SQL can
be written:

1. **Approval storage:** confirm that approval metadata and recruiter request
   metadata belong on `integration_sync_tasks`, rather than in a separate
   request table.
2. **Operational state model:** confirm the separate `approval_status` model;
   do not add `awaiting_approval` to the v1.6/v1.7 operational status set
   without approval.
3. **Active-operation marker:** approve `active_sync` or an equivalent
   `superseded_at`/current-operation design for the partial unique index.
4. **Destination row lifecycle:** approve whether an external row reference is
   returned by the provider adapter and which canonical representation is
   stored in `destination_row_key`.
5. **Provider row movement:** define how the adapter handles a row whose
   numeric position changes while its hidden `application_id` remains stable.
6. **Pre-0012 actor authority:** confirm the server-side application boundary
   and whether migration 0009 may rely on the existing `profiles` table for
   role checks while final authentication integration remains assigned to
   migration 0012.
7. **RPC grants:** confirm whether `postgres` receives request/approval
   execution in addition to worker execution, and how the application server
   is represented in production.
8. **Snapshot value types:** approve canonical representations for the ten
   visible Sheets fields, especially `years of experience`, `score`,
   `recommendation`, and `date_added`.
9. **Rejection retention:** confirm whether rejected pending requests retain
   request metadata but never receive a payload snapshot.
10. **Retry ownership:** confirm whether a retryable failed task retains
    `active_sync = true` and blocks a new request until it is completed,
    permanently failed, or explicitly superseded.

## 9. Status and guardrails

This document is **PROPOSED --- NOT YET APPROVED**.

Do not modify v1.7, create migration 0009, execute SQL, connect to Supabase,
modify unrelated files, stage changes, or commit changes based solely on this
document.

