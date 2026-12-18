# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.7.2  
**Status:** **PROPOSED --- NOT YET APPROVED**  
**Supersedes:** conflicting provisions of v1.7 and v1.7.1 only after explicit approval  
**Baseline documents:** `n8n_Integration_Contract_v1.7.md` and `n8n_Integration_Contract_v1.7.1.md`  
**Database sequence:** 0007 history and audit, 0008 processing jobs, 0009 integration sync, 0010 email tasks, 0011 indexes and validation, 0012 authentication profiles

## 1. Purpose and document relationship

This document is a proposed completion of the v1.7.1 corrections. It leaves
v1.7 and v1.7.1 unchanged. Their provisions remain in force except where this
document expressly resolves or replaces them.

This document is documentation only. It does not create migration 0009,
authorize SQL execution, approve a Google provider configuration, or complete
the authentication work assigned to migration 0012.

The contract continues to preserve the following architecture:

- Supabase is the source of truth.
- n8n is a worker/orchestration layer.
- CV extraction and Gemini assessment use the existing migration-0008
  `processing_jobs` queue and `claim_token` fencing.
- Google Sheets synchronization is separate from CV screening and assessment.
- Email dispatch is separate from both screening and Sheets synchronization.
- AI recommendations never change recruitment status automatically.
- Sheets failures never roll back authoritative Supabase records.
- The migration order and responsibilities are unchanged.

## 2. Implemented database boundary

This contract is reconciled against migrations 0001--0008:

- Migration 0003 implements published job versions and
  `job_versions.min_evidence_coverage_percent`.
- Migration 0006 implements provider/calculated assessment scores, evidence
  coverage fields, disagreement fields, immutable assessment safeguards, and
  separate assessment overrides.
- Migration 0007 implements append-only history/audit structures. Its actor
  types are `user` and `system`; this contract does not introduce an
  `integration` actor.
- Migration 0008 implements only CV extraction and application-assessment
  processing jobs. It uses `claim_token`, leases, `FOR UPDATE SKIP LOCKED`,
  and service-role worker RPCs.
- Migrations 0001--0008 contain no `integration_sync_tasks` table or Sheets
  synchronization RPCs.
- Migrations 0001--0008 contain no RLS policies. They revoke direct table
  access and use controlled RPCs.

Migration 0009 must not modify these existing objects or reuse
`processing_jobs` for Sheets work.

## 3. Synchronization identity model

Three identities must remain distinct:

| Identity | Meaning | Stability |
|---|---|---|
| `entity_id` / `application_id` | Stable Supabase application UUID | Durable business identity |
| `destination_row_key` | Cached opaque provider locator for a Google Sheets row | Replaceable cache; not business identity |
| `idempotency_key` | Identity of one approved synchronization operation | Unique per operation; new approved update gets a new key |

The hidden managed Sheets column stores the stable `application_id`. It is the
primary matching identity. `destination_row_key` is only a cached provider
locator and may be NULL, stale, or changed after rows are inserted, deleted,
sorted, or moved.

The system must never use candidate email alone as row identity.

## 4. Proposed migration 0009 table

Migration 0009 proposes `public.integration_sync_tasks` for the initial
Google Sheets application synchronization workflow.

### 4.1 Request and approval fields

- `id uuid PRIMARY KEY`;
- `integration_key text NOT NULL`, restricted initially to `google_sheets`;
- `entity_type text NOT NULL`, restricted initially to `application`;
- `entity_id uuid NOT NULL REFERENCES public.applications(id) ON DELETE RESTRICT`;
- `requested_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT`;
- `requested_at timestamptz NOT NULL`;
- `approval_status text NOT NULL`, one of `pending`, `approved`, `rejected`;
- `approved_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT`;
- `approved_at timestamptz`;
- `approval_reason text`, bounded and required for rejection;
- `rejected_at timestamptz` where retained as an explicit audit timestamp.

Rejected requests retain request and rejection metadata but never receive a
processable snapshot.

### 4.2 Snapshot fields

- `payload jsonb`, NULL until approval;
- `payload_version text`, NULL until approval;
- `payload_hash text`, NULL until approval;
- `snapshot_created_at timestamptz`, NULL until approval;
- `destination_key text NOT NULL`;
- `destination_row_key text`, NULL until a provider row is located or
  created and its reference is confirmed;
- `application_id` is represented by `entity_id` and must also be present in
  the approved payload as the hidden managed-column value.

The approved visible payload keys remain exactly:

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

The first ten keys are the approved visible columns. `application_id` is the
hidden managed column. No arbitrary JSON keys are accepted.

Canonical snapshot representations are:

- `name`: non-empty string;
- `years of experience`: finite numeric value, non-negative;
- `software`: string or approved normalized string representation;
- `sector`: string;
- `score`: finite numeric value in the approved 0--100 range;
- `strength`: string representation of the approved summary;
- `gaps`: string representation of the approved summary;
- `recommendation`: string restricted to the approved recommendation values;
- `email`: candidate email string, retained as an approved visible field but
  never used alone for matching;
- `date_added`: ISO 8601 timestamp string; and
- `application_id`: canonical lowercase UUID string equal to `entity_id`.

The exact serialization of structured strengths/gaps and the final approved
recommendation enum must be confirmed before migration SQL is written. The
allowlist itself is not optional.

### 4.3 Operational and fencing fields

- `status text NOT NULL`, one of `queued`, `processing`, `synced`, `failed`;
- `provider_outcome text NOT NULL DEFAULT 'none'`, one of `none`,
  `confirmed_success`, `confirmed_failure`, `uncertain`;
- `reconciliation_required boolean NOT NULL DEFAULT false`;
- `active_sync boolean NOT NULL DEFAULT false`;
- `attempt_count integer NOT NULL DEFAULT 0`;
- `max_attempts integer NOT NULL DEFAULT 3`;
- `next_attempt_at timestamptz`;
- `last_error_code text`;
- `last_error_summary text`;
- `idempotency_key text NOT NULL`;
- `locked_at timestamptz`;
- `locked_by text`;
- `lease_expires_at timestamptz`;
- `claim_token uuid`;
- `synced_at timestamptz`;
- `created_at timestamptz NOT NULL`;
- `updated_at timestamptz NOT NULL`.

`provider_outcome` and `reconciliation_required` distinguish a confirmed
failure from an uncertain external result without adding an ambiguous new
operational status. An uncertain task is not retryable by the normal worker.

## 5. State model and invariants

The following combinations are valid:

| Approval | Operational status | Active sync | Provider outcome | Meaning |
|---|---|---:|---|---|
| `pending` | `queued` | false | `none` | Recruiter request awaiting Admin decision; no snapshot |
| `rejected` | `queued` | false | `none` | Rejected request retained for history; never claimable |
| `approved` | `queued` | true | `none` or `confirmed_failure` | Complete immutable snapshot eligible for processing |
| `approved` | `processing` | true | `none` | Claimed by one worker with valid lease/token |
| `approved` | `failed` | true | `confirmed_failure` | Retryable failure retaining operation ownership |
| `approved` | `failed` | true | `uncertain` | External result unresolved; reconciliation required; never claimable |
| `approved` | `synced` | false | `confirmed_success` | Historical completed operation |
| `approved` | `failed` | false | `confirmed_failure` | Permanent/exhausted failure released by guarded operation |

The database constraints and RPC guards must enforce:

- pending and rejected requests are never claimable;
- approved status requires a complete payload snapshot, version, hash, and
  approval identity/time;
- queued/processing/synced tasks require `approval_status = 'approved'`;
- pending and rejected requests cannot have `active_sync = true`;
- uncertain tasks have `reconciliation_required = true`, `active_sync = true`,
  no worker lease, and cannot be claimed or retried normally;
- synced tasks have `active_sync = false`, `provider_outcome =
  'confirmed_success'`, and `synced_at IS NOT NULL`;
- non-synced tasks have `synced_at IS NULL`;
- processing requires valid lease fields and `claim_token`;
- non-processing states clear lease fields and claim token;
- attempt counts are non-negative and cannot exceed `max_attempts`; and
- only authorized RPCs can perform transitions.

A synced task is historical and cannot be reused. A later synchronization,
including a reassessment-driven update or manual resynchronization, creates a
new task, new approved snapshot, and new idempotency key.

## 6. Active-operation uniqueness

### 6.1 Required uniqueness rule

The active-operation lock must be based on the stable application identity,
not on the provider row locator:

```text
UNIQUE (integration_key, destination_key, entity_id)
WHERE active_sync = true
```

This prevents duplicate initial appends when `destination_row_key` is NULL and
prevents concurrent updates to the same application/destination pair.

Historical synced tasks have `active_sync = false` and therefore do not block
later approved synchronization operations.

The constraint must be backed by a partial unique index and by RPC logic that
handles the unique-violation race safely. A check-then-insert sequence is not
sufficient.

### 6.2 Destination-row index

The provider locator remains separately searchable:

```text
(integration_key, destination_key, destination_row_key)
```

This is a non-unique lookup index unless a separately approved provider rule
can prove uniqueness. It must not be the active-operation lock.

## 7. Snapshot immutability

Create a database trigger such as
`integration_sync_tasks_guard_snapshot_immutability()`.

Once `approval_status = 'approved'`, the trigger rejects changes to:

- `approval_status`, `requested_by`, `requested_at`, `approved_by`,
  `approved_at`, `approval_reason`;
- `integration_key`, `entity_type`, `entity_id`, `destination_key`;
- `payload`, `payload_version`, `payload_hash`, and `snapshot_created_at`; and
- the approved operation’s idempotency identity.

The trigger permits only guarded operational updates to status, provider
outcome, reconciliation flag, retry/error fields, active-operation ownership,
lease fields, `destination_row_key`, `synced_at`, and `updated_at`.

The approval RPC must be the only path that transitions a complete pending
request to approved. It must lock the row, derive and validate the snapshot,
compute the hash, and set approval fields and `active_sync = true` atomically.

The trigger function and table have no direct client execution path. Direct
table privileges are revoked, and worker/Admin operations use narrowly scoped
RPCs.

## 8. Admin authorization boundary

### 8.1 What the database RPC can and cannot prove

A profile UUID supplied as an RPC argument is not proof of the caller’s
identity. A `SECURITY DEFINER` function that checks only that UUID and its
role cannot independently authenticate the person who invoked it.

Before migration 0012, the trusted identity-binding component is the
server-side application boundary: the Next.js server route/domain service
that receives the authenticated session, derives the actor profile from that
session’s authenticated subject, verifies the profile is active and has the
required role, and invokes the privileged RPC without allowing the client to
select the actor UUID.

The RPC remains responsible for rechecking the supplied actor profile’s
existence, active state, and role. That is authorization validation, not caller
authentication. The contract must not claim otherwise.

### 8.2 Grants and limitations

- n8n receives only worker RPC execution through the service-role boundary.
- Browser clients receive no direct table privileges and no approval RPC
  grant before the final migration-0012 authentication model is implemented
  and tested.
- The application server is the only component permitted to invoke request,
  approval, rejection, and Admin reconciliation RPCs before that point.
- The application server must not accept a caller-selected `actor_profile_id`.
- Migration 0009 must not create authenticated Admin RLS policies.
- Migration 0012 must finalize and test the binding between authenticated
  identities, profiles, roles, and browser-facing authorization.

The existing `profiles` table from migration 0002 may be used for server-side
role checks if those rows are present, but that does not mean migration 0009
has completed the final authentication-profile integration assigned to 0012.

## 9. Google Sheets row lookup and movement

### 9.1 Update algorithm

Before every update, the worker searches the configured spreadsheet/tab using
the hidden managed `application_id` column. The cached `destination_row_key`
may be tried as an optimization, but it must be verified against the hidden
application ID and approved snapshot before use.

Numeric row positions are never treated as permanent identity. Rows may move
when users insert, delete, sort, or otherwise reorganize the sheet.

### 9.2 Lookup outcomes

**Exactly one matching row:**

- verify its `application_id` equals the task’s `entity_id`;
- verify the existing row is compatible with the approved snapshot and
  destination policy;
- update that row rather than append another row; and
- record the provider row reference only after external success is confirmed.

**Zero matching rows:**

- for a new approved operation that has not been submitted, an append is safe;
- after a confirmed provider failure, retry/append is safe only when the
  provider confirms the request was not applied or the adapter provides a
  verified idempotent no-apply result;
- after a timeout, lost response, or other uncertain outcome, zero rows is not
  by itself proof that no append occurred. The task remains uncertain and
  requires reconciliation or a provider-backed confirmation before append.

**Multiple matching rows:**

- do not select one automatically;
- do not delete, rewrite, or append a replacement;
- retain active ownership and require Admin reconciliation.

**One matching row with mismatched contents:**

- do not mark the task synced;
- preserve the approved snapshot;
- retain or enter reconciliation-required state; and
- require Admin decision when the mismatch cannot be explained by an
  approved concurrent update.

## 10. Uncertain provider outcomes and reconciliation

### 10.1 Outcome distinction

A confirmed provider failure means the provider has established that the
operation was not applied. It may be retried according to the bounded retry
policy.

An uncertain outcome includes a timeout, connection loss, worker crash, or
lost response after the provider may have accepted or completed an append or
update. It is not equivalent to failure.

When an outcome is uncertain, the worker must:

- set `provider_outcome = 'uncertain'`;
- set `reconciliation_required = true`;
- set operational status to `failed` without treating it as an ordinary
  retryable failure;
- clear the worker lease and claim token;
- retain `active_sync = true`; and
- prohibit normal claim, retry, and replacement append operations.

The active-operation index therefore continues to block another task for the
same `(integration_key, destination_key, entity_id)`.

### 10.2 Reconciliation process

An authorized Admin reconciliation RPC or server-side reconciliation service:

1. loads the immutable approved snapshot;
2. searches the destination using hidden `application_id`;
3. evaluates the zero, one, or multiple-row result from section 9;
4. for exactly one row, verifies the row contents against the approved
   snapshot and destination policy; and
5. records a guarded terminal decision without changing the snapshot.

If exactly one row exists and its contents match the approved snapshot, the
operation is marked confirmed successful, `status` becomes `synced`,
`provider_outcome` becomes `confirmed_success`, `synced_at` is set, and
`active_sync` is released.

If no row exists, retry/append is safe only when the provider or adapter has
confirmed that the original request was not applied. A mere absence after a
timeout is insufficient. In that case the task remains uncertain until an
Admin establishes a safe retry decision.

If multiple rows exist, or one row exists with unexplained mismatched content,
the task remains active and requires Admin reconciliation. No automatic
duplicate append is permitted.

Only an authorized reconciliation decision may release `active_sync` after an
uncertain result. A stale worker cannot release it.

## 11. RPC responsibilities

Migration 0009 should define narrowly scoped, `SECURITY DEFINER` RPCs using
`SET search_path = ''`, fully qualified names, and service-side grants:

- `request_integration_sync`: creates a pending request without a snapshot;
- `approve_integration_sync`: authenticates through the server boundary,
  rechecks Admin authorization, creates the complete snapshot/hash, and
  atomically enables one active operation;
- `reject_integration_sync`: records an Admin rejection without a snapshot;
- `enqueue_integration_sync_task`: makes only an approved operation eligible,
  preserving idempotency and active-operation uniqueness;
- `claim_integration_sync_tasks`: uses `FOR UPDATE SKIP LOCKED`, claims only
  approved non-uncertain active tasks, and creates a `claim_token` lease;
- `recover_expired_integration_sync_tasks`: recovers only genuinely expired
  ordinary processing leases; it must not retry uncertain outcomes;
- `renew_integration_sync_task_lease`: requires worker identity and matching
  unexpired `claim_token`;
- `complete_integration_sync_task`: requires valid ownership and confirmed
  provider success before setting `synced` and releasing active ownership;
- `retry_integration_sync_task`: handles confirmed failures only, applies
  deterministic bounded backoff, and retains active ownership; and
- `fail_integration_sync_task`: records permanent/exhausted failures and
  releases active ownership only when the failure is confirmed and the RPC is
  authorized to do so.

An additional `reconcile_integration_sync_task` RPC is required for uncertain
outcomes. It must implement the row lookup and decision rules in section 10.

All worker mutations must require task ID, worker ID, and the current
`claim_token` where the task is leased. Admin approval, rejection, and
reconciliation must require an actor derived and bound by the trusted
application server.

## 12. Constraints, triggers, and indexes

Migration 0009 should include constraints for:

- Google Sheets/application-only integration scope;
- restrictive application foreign key;
- payload object shape and exact allowlist;
- payload `application_id` equal to `entity_id`;
- snapshot required exactly when approved;
- approval/rejection actor and reason requirements;
- valid approval and operational status combinations;
- active-operation and uncertain-outcome invariants;
- bounded attempts and error strings;
- processing lease/claim-token shape;
- synced timestamp shape; and
- lease ordering.

It should include:

- a partial unique index on
  `(integration_key, destination_key, entity_id)` where `active_sync = true`;
- a unique index on `idempotency_key`;
- a non-unique destination-row lookup index on
  `(integration_key, destination_key, destination_row_key)`;
- an eligible-task index covering approved queued tasks and retry timing;
- an expired-lease index on `lease_expires_at` for ordinary processing tasks;
- an entity/task history index on `(entity_id, created_at DESC)`; and
- an approval/reconciliation administration index.

It should include the snapshot immutability trigger described in section 7
and an `updated_at` trigger using the existing `public.set_updated_at()`
helper.

## 13. Retry, idempotency, and ownership

These controls work together as follows:

- The idempotency key prevents duplicate creation of the same logical
  approved operation.
- The partial active-operation index prevents multiple active operations for
  the same application and destination, including initial appends with no
  known provider row key.
- The immutable payload/hash ensures every external attempt refers to the same
  approved data.
- The claim token and lease prevent stale workers from mutating a task after
  recovery or replacement ownership.
- Confirmed failures may retry with bounded deterministic backoff while
  retaining active ownership.
- Uncertain outcomes retain active ownership and cannot enter normal retry.
- Reconciliation establishes whether the provider applied the snapshot before
  releasing ownership or permitting a safe retry.
- Completion releases active ownership only after confirmed external success.
- A new approved synchronization always has a new task, snapshot, and
  idempotency key.

## 14. Privileges and audit boundary

Migration 0009 should enable RLS on its new table and revoke direct table
privileges from `PUBLIC`, `anon`, `authenticated`, and `service_role`,
following migration 0008.

Worker RPCs are intended for `service_role` and `postgres`, subject to final
deployment review. Browser-facing approval RPC execution must not be granted
to `authenticated` before migration 0012 completes the final authentication
and authorization model.

Migration 0009 must not modify migration 0007’s actor types, action whitelist,
or audit functions. If integration actions require audit records, that must be
handled by a later approved audit extension or an approved existing system
actor path.

## 15. Remaining prerequisites before migration 0009

The following are technical prerequisites, not silent assumptions:

1. Confirm the server component that binds the authenticated session subject
   to the profile UUID and ensure clients cannot select another actor.
2. Confirm how the application server is granted privileged RPC execution in
   the pre-0012 environment.
3. Confirm the final recommendation enum and serialization for structured
   `strength` and `gaps` values.
4. Confirm the Google provider’s row-reference format and whether its lookup
   API can reliably search the hidden `application_id` column.
5. Confirm the provider/adapter guarantee needed to classify a zero-row result
   after an uncertain request as safe to retry.
6. Confirm the Admin reconciliation interface and audit treatment without
   modifying migration 0007’s actor model.
7. Confirm exact retry delays and maximum attempts for Sheets operations.
8. Confirm the final migration-0012 authentication/profile policy before
   granting any browser-facing RPC access.

## 16. Status and guardrails

This document is **PROPOSED --- NOT YET APPROVED**.

Do not modify v1.7 or v1.7.1, create migration 0009, execute SQL, connect to
Supabase, modify unrelated files, stage changes, or commit changes based only
on this document.

