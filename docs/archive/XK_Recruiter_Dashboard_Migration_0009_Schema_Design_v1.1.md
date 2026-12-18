# XK Recruiter Dashboard — Migration 0009 Schema Design

**Version:** 1.1  
**Status:** **DESIGN PROPOSAL — READY FOR FINAL REVIEW**  
**Phase:** Phase 2 — targeted architecture correction pass  
**Supersedes for review:** `XK_Recruiter_Dashboard_Migration_0009_Schema_Design_v1.0.md`  
**Baseline:** Approved architecture contract v1.7.8

This document preserves v1.0 unchanged and records the corrected migration-0009
design. It is design notation only, not executable migration SQL.

## 1. Corrections applied

1. Attempt history is finalized and immutable. The task owns the live attempt
   phase projection; a finalized attempt row and the corresponding task
   transition are inserted/updated atomically.
2. `reconciliation_outcome` is removed from `integration_sync_attempts`.
   Reconciliation conclusions exist only in
   `integration_sync_reconciliations`.
3. Task projections now explicitly include
   `current_attempt_id`, `current_attempt_number`,
   `current_provider_attempt_phase`, and `current_attempt_outcome`.
4. Request idempotency is separate from approved-operation idempotency.
5. Destination/integration consistency is enforced with a composite foreign-key
   design; the integration key is preferably derived from the destination.
6. RLS is enabled on all four integration tables, with no browser-facing table
   policies. Direct table privileges are revoked from `PUBLIC`, `anon`,
   `authenticated`, and `service_role`; only explicitly granted RPC execution
   is available to the trusted application server.
7. Lease expiry is validated inside every fenced worker RPC, not in a
   time-dependent `CHECK` constraint.
8. Permanent failure and uncertain failure have distinct required state
   combinations.
9. Duplicate approvals, duplicate claims, expired leases, repeated
   reconciliation requests, and each crash boundary are specified.

## 2. Scope and preserved architecture

The design adds these migration-0009 tables:

- `integration_destinations`;
- `integration_sync_tasks`;
- `integration_sync_attempts`;
- `integration_sync_reconciliations`.

The existing one-agency-per-Supabase-project boundary is preserved. Destination
ownership uses the actual `agency_settings(id)` UUID primary key from migration
0002. `application_id` is the stable Google Sheets business identity. Provider
row locators are cached references only.

`processing_jobs` is not reused or changed. Its migration-0008 claim-token and
lease conventions are adopted by the integration worker RPCs. Migration-0007
actor types remain `user` and `system`.

## 3. Relationship diagram

```text
agency_settings(id)
        │
        └──< integration_destinations
                    │
applications(id) ───┼──< integration_sync_tasks
                    │          │
                    │          ├──< integration_sync_attempts
                    │          └──< integration_sync_reconciliations
                    │                         ▲
                    └────────────────────────┘
```

Every task has one application and one stable destination. Every attempt and
reconciliation belongs to exactly one task. A reconciliation references the
specific finalized provider attempt it evaluates.

## 4. Common state vocabulary

### 4.1 Provider attempt outcome

This records what happened to one external provider attempt and is immutable
once the attempt history row is finalized:

- `not_attempted` — the provider side effect is proven not to have begun;
- `confirmed_success` — provider evidence establishes that the approved write
  was applied;
- `confirmed_failure` — provider evidence establishes that the write was not
  applied and the provider failed it;
- `uncertain` — the provider may have accepted the write, including an
  unverified timeout.

An absent row after timeout is not `not_attempted` or `confirmed_failure`.

### 4.2 Admin reconciliation outcome

This is a later Admin conclusion and is never written into the attempt row:

- `confirmed_applied`;
- `confirmed_not_applied`;
- `unresolved`.

An original `uncertain` provider outcome remains `uncertain` permanently even
after reconciliation.

### 4.3 Operational task status

This is a separate mutable projection:

- `NULL` for pending and rejected requests;
- `queued`;
- `processing`;
- `retry_wait`;
- `failed`;
- `synced`.

`current_attempt_outcome` is a task projection of the latest finalized attempt,
not a replacement for the immutable attempt history. It may be `NULL` while an
attempt is active and has not yet been finalized.

## 5. `integration_destinations`

### 5.1 SQL-like definition

```text
integration_destinations
  id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY
  agency_settings_id uuid NOT NULL
  integration_key text NOT NULL
  provider text NOT NULL DEFAULT 'google_sheets'
  destination_key text NOT NULL
  display_name text NOT NULL
  google_account_ref text NOT NULL
  spreadsheet_id text NOT NULL
  sheet_gid bigint NOT NULL
  sheet_title text NOT NULL
  is_active boolean NOT NULL DEFAULT true
  created_by uuid NULL
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()

  PRIMARY KEY (id)
  FOREIGN KEY (agency_settings_id) REFERENCES agency_settings(id)
    ON DELETE RESTRICT
  FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE RESTRICT
  UNIQUE (agency_settings_id, integration_key, destination_key)
  UNIQUE (id, integration_key)
```

Checks require non-empty trimmed text, `provider = 'google_sheets'`,
`sheet_gid >= 0`, and valid bounded identifiers. The final SQL must use
concrete length/trim checks; the notation above is not executable SQL.

`id` is immutable stable destination identity. `destination_key` is an
operator-facing key and is immutable after first reference by a task. A changed
spreadsheet, account, or tab must create a new destination or an explicitly
versioned configuration; it must not redirect approved tasks.

### 5.2 Destination/integration consistency

The preferred design derives a task’s integration key from its destination and
does not accept an independently supplied task integration key.

For cases where the task stores the key for efficient lookup, the destination
table exposes the proposed unique key `(id, integration_key)`, and the task
uses the composite foreign key:

```text
integration_sync_tasks(destination_id, integration_key)
  REFERENCES integration_destinations(id, integration_key)
```

Thus a task cannot pair a Google Sheets destination with a different
integration key. The application-server RPC must also perform the same check
before insertion or approval.

### 5.3 Indexes, privileges, retention

- Unique `(agency_settings_id, integration_key, destination_key)`.
- Unique `(id, integration_key)` for the composite task foreign key.
- Lookup index on `(agency_settings_id, integration_key, is_active)`.
- Lookup index on `(spreadsheet_id, sheet_gid)` where provider reconciliation
  needs the target.
- No deletion while referenced; `ON DELETE RESTRICT` applies to all references.
- Deactivation is an Admin operation and does not alter existing snapshots.

RLS is enabled. There are no policies for `anon` or `authenticated`, and no
direct table grants are provided to `PUBLIC`, `anon`, `authenticated`, or
`service_role`. Destination changes occur only through trusted RPCs.

## 6. `integration_sync_tasks`

### 6.1 SQL-like definition

```text
integration_sync_tasks
  id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY
  destination_id uuid NOT NULL
  integration_key text NOT NULL
  application_id uuid NOT NULL

  request_state text NOT NULL DEFAULT 'pending'
  operational_status text NULL
  active_sync boolean NOT NULL DEFAULT false
  reconciliation_required boolean NOT NULL DEFAULT false

  request_idempotency_key text NOT NULL
  approved_operation_idempotency_key text NULL

  requested_by uuid NULL
  requested_at timestamptz NOT NULL DEFAULT clock_timestamp()
  approved_by uuid NULL
  approved_at timestamptz NULL
  rejected_by uuid NULL
  rejected_at timestamptz NULL
  rejection_reason text NULL

  approved_payload jsonb NULL
  approved_payload_version text NULL
  approved_payload_hash text NULL
  approved_destination_snapshot jsonb NULL
  approved_destination_snapshot_version text NULL
  approved_destination_snapshot_hash text NULL

  current_attempt_id uuid NULL
  current_attempt_number integer NULL
  current_provider_attempt_phase text NULL
  current_attempt_outcome text NULL
  destination_row_key text NULL

  attempt_count integer NOT NULL DEFAULT 0
  max_attempts integer NOT NULL DEFAULT 3
  available_at timestamptz NULL
  last_error_code text NULL
  last_error_summary text NULL

  locked_at timestamptz NULL
  locked_by text NULL
  lease_expires_at timestamptz NULL
  claim_token uuid NULL

  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
  completed_at timestamptz NULL

  FOREIGN KEY (destination_id, integration_key)
    REFERENCES integration_destinations(id, integration_key)
    ON DELETE RESTRICT
  FOREIGN KEY (application_id) REFERENCES applications(id)
    ON DELETE RESTRICT
  FOREIGN KEY (requested_by) REFERENCES profiles(id) ON DELETE RESTRICT
  FOREIGN KEY (approved_by) REFERENCES profiles(id) ON DELETE RESTRICT
  FOREIGN KEY (rejected_by) REFERENCES profiles(id) ON DELETE RESTRICT
```

The task’s `current_attempt_id` is an operational reference to the active or
latest attempt identity. It is not required to be a foreign key while an
attempt is in progress because the immutable history row is inserted only when
the attempt is finalized. After finalization, the guarded completion
transaction verifies that the task projection and inserted history row agree.
If strict referential integrity for the live projection is required, the
implementation may add a separate nullable `reserved_attempt_id` structure;
that is an open implementation choice, not an existing capability.

### 6.2 Request and approval idempotency

`request_idempotency_key` identifies the user/application request before
approval. It is supplied or derived by the application server and is unique for
the agency/application/destination/request purpose. A repeated pending request
returns the existing pending task rather than inserting another task. A
repeated request after rejection returns the existing rejected task and does
not silently reopen it; a new request key is required for a new approval cycle.

`approved_operation_idempotency_key` is NULL until approval. During one atomic
approval transaction, the server:

1. locks the pending task;
2. validates Admin authority and ownership;
3. constructs the explicit payload allowlist;
4. captures the destination snapshot;
5. canonicalizes both snapshots and calculates their hashes;
6. derives the approved-operation key from the integration, stable destination
   ID, application ID, payload hash, and destination snapshot hash;
7. checks for an existing approved task with the same key; and
8. either applies the approval once or returns the already approved task.

Safe retries preserve this approved key. A new approved payload/snapshot or a
new reassessment receives a new approved-operation key. A duplicate approval
cannot create a second active operation or overwrite an approved snapshot.

Proposed unique constraints:

- unique `(request_idempotency_key)` within the task’s project boundary;
- unique `approved_operation_idempotency_key` when non-null;
- partial unique active-operation index on
  `(integration_key, destination_id, application_id)` where
  `request_state = 'approved'` and `active_sync = true`.

The exact request-key scope and canonical key encoding remain implementation
dependencies, but the two phases must not share one nullable key.

### 6.3 State constraints

`request_state` is `pending`, `approved`, or `rejected`.

Required combinations:

| Request state | Operational status | Active | Reconciliation required |
|---|---|---:|---:|
| pending | NULL | false | false |
| rejected | NULL | false | false |
| approved, awaiting queue transition | queued | true | false |
| approved, executing | processing | true | false |
| approved, safe retry scheduled | retry_wait | true | false |
| approved, permanent provider failure | failed | false | false |
| approved, uncertain outcome | failed | true | true |
| approved, completed | synced | false | false |

Checks must enforce:

- pending/rejected always have null operational status and `active_sync=false`;
- approved tasks have complete immutable snapshots and approval actor/time;
- `reconciliation_required` requires approved, failed, and active;
- `reconciliation_required` forbids worker retry, replacement append, and
  automatic queueing;
- `synced` requires inactive, no reconciliation requirement, and completion
  time;
- `current_attempt_id`, `current_attempt_number`, and
  `current_provider_attempt_phase` are either consistently null before an
  attempt or consistently populated during an active attempt;
- `current_attempt_outcome` is one of the four provider outcomes when present;
- permanent `failed` requires `active_sync=false`,
  `reconciliation_required=false`, and the latest finalized outcome to be
  `confirmed_failure` or an explicitly recorded non-provider terminal error;
- uncertain `failed` requires `active_sync=true`,
  `reconciliation_required=true`, and latest outcome `uncertain`;
- a non-null `completed_at` is allowed only for `synced`.

Lease presence/shape checks may require processing rows to contain lock fields,
but whether a lease is expired is evaluated by RPCs using the current clock.
No time-dependent `CHECK (lease_expires_at > now())` is permitted.

### 6.4 Payload and destination snapshots

The payload allowlist is exactly the approved visible columns plus the hidden
identity:

`name`, `years_of_experience`, `software`, `sector`, `score`, `strength`,
`gaps`, `recommendation`, `email`, `date_added`, and hidden `application_id`.

The destination snapshot contains, at minimum, `provider`, `integration_key`,
`destination_id`, `agency_settings_id`, `google_account_ref`,
`spreadsheet_id`, `sheet_gid`, and `sheet_title`. Any additional provider
field that materially changes the target must be explicitly added to the
allowlist and schema version.

Canonical serialization is proposed as deterministic UTF-8 JSON with sorted
keys, normalized strings, explicit nulls, fixed schema-version field order, and
no insignificant whitespace. Proposed hashes are SHA-256 hexadecimal strings.
The exact encoding must be frozen before migration SQL.

Snapshots, versions, hashes, destination/application identity, and approved
idempotency are immutable after approval. A guarded trigger and RPC checks must
both reject later mutation.

### 6.5 Task indexes, retention, and privileges

- Unique request idempotency key.
- Partial unique approved-operation idempotency key when non-null.
- Partial unique active operation on
  `(integration_key, destination_id, application_id)` where active.
- Claimable-work index on available queued/retry work.
- Expired-lease lookup index on `lease_expires_at` for processing rows.
- Reconciliation-required lookup index.
- Application, destination, current-attempt, and creation-time indexes.

Operational tasks are retained while history references them. Direct table
updates/deletes are denied to all ordinary roles. RLS is enabled with no browser
policies; all mutation is through trusted RPCs.

## 7. `integration_sync_attempts`

### 7.1 Finalized immutable history

```text
integration_sync_attempts
  id uuid NOT NULL PRIMARY KEY
  task_id uuid NOT NULL
  attempt_number integer NOT NULL
  worker_id text NULL

  attempt_phase text NOT NULL
  prepared_at timestamptz NULL
  started_at timestamptz NULL
  completed_at timestamptz NOT NULL
  provider_outcome text NOT NULL
  provider_attempt_reference text NULL
  provider_row_locator text NULL
  error_code text NULL
  error_summary text NULL
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()

  FOREIGN KEY (task_id) REFERENCES integration_sync_tasks(id)
    ON DELETE RESTRICT
  UNIQUE (id, task_id)
  UNIQUE (task_id, attempt_number)
```

The history table contains only finalized attempts. It has no
`reconciliation_outcome` column. Reconciliation is a separate later event.

`provider_outcome` is one of `not_attempted`, `confirmed_success`,
`confirmed_failure`, or `uncertain`. `attempt_phase` is finalized as one of
`prepared`, `started`, or `completed`; the final phase must be consistent with
the outcome and timestamps. A finalized attempt is never updated or deleted.

### 7.2 Live phase and finalization protocol

The task stores the live phase in:

- `current_attempt_id`;
- `current_attempt_number`;
- `current_provider_attempt_phase`;
- `current_attempt_outcome`.

At preparation, a fenced RPC reserves an attempt UUID/number in the task
projection and records phase `prepared`. No history row is inserted yet.

At provider start, a fenced RPC changes the task projection to `started` before
the external side effect. The provider call occurs only after that transaction
commits.

At terminalization, one fenced transaction:

1. verifies task ID, worker identity, matching claim token, and unexpired lease;
2. determines the final provider outcome;
3. inserts the immutable finalized attempt row;
4. updates the task’s current attempt projection, status, active flag, retry or
   reconciliation fields, and lease fields; and
5. commits all changes together.

The attempt history row is never mutated to reflect a later reconciliation.

If intermediate phase history is required for forensic detail, the proposed
extension is a separate append-only `integration_sync_attempt_events` table
with event UUID, task ID, reserved attempt ID, phase, actor/worker, timestamp,
and sanitized metadata. It must not turn `integration_sync_attempts` into a
mutable lifecycle table. The base four-table design does not require this
extension because the task projection plus finalized attempt history captures
the required operational and durable facts.

### 7.3 Attempt constraints and indexes

- Unique `(task_id, attempt_number)`.
- Unique `(id, task_id)` for reconciliation composite references.
- Index `(task_id, created_at)`.
- Index `(provider_outcome, created_at)`.
- Index `(provider_attempt_reference)` when non-null.
- Bounded worker/error/reference fields.
- `not_attempted` is permitted only for a finalized prepared attempt whose
  provider side effect is proven not to have begun.
- `confirmed_failure` requires provider evidence that the approved write was
  not applied.
- `uncertain` is required for an ambiguous timeout or any possible provider
  side effect.

Attempts are retained with their parent tasks and reconciliation records. No
ordinary retention job may delete or rewrite them.

RLS is enabled with no browser-facing policies. Direct table privileges are
revoked from `PUBLIC`, `anon`, `authenticated`, and `service_role`.

## 8. `integration_sync_reconciliations`

### 8.1 SQL-like definition

```text
integration_sync_reconciliations
  id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY
  task_id uuid NOT NULL
  attempt_id uuid NOT NULL
  outcome text NOT NULL
  evidence_type text NOT NULL
  evidence_summary text NOT NULL
  provider_operation_reference text NULL
  decided_by uuid NOT NULL
  decided_at timestamptz NOT NULL DEFAULT clock_timestamp()
  resulting_status text NOT NULL
  resulting_active_sync boolean NOT NULL
  resulting_reconciliation_required boolean NOT NULL
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()

  FOREIGN KEY (task_id) REFERENCES integration_sync_tasks(id)
    ON DELETE RESTRICT
  FOREIGN KEY (attempt_id, task_id)
    REFERENCES integration_sync_attempts(id, task_id) ON DELETE RESTRICT
  FOREIGN KEY (decided_by) REFERENCES profiles(id) ON DELETE RESTRICT
```

`outcome` is `confirmed_applied`, `confirmed_not_applied`, or `unresolved`.
Evidence types are closed by a check constraint, with proposed values
`single_row_snapshot_match`, `provider_operation_reference`,
`provider_negative_confirmation`, `provider_adapter_guarantee`, and
`insufficient_evidence`.

### 8.2 Reconciliation transitions

| Outcome | Evidence requirement | Atomic task result |
|---|---|---|
| `confirmed_applied` | Exactly one destination row matches hidden `application_id` and approved snapshot, or a conclusive provider operation reference establishes this approved write | `synced`, inactive, reconciliation cleared |
| `confirmed_not_applied` | Reliable provider negative evidence or adapter guarantee; timeout/absent row alone is insufficient | `queued` or `retry_wait`, active, reconciliation cleared |
| `unresolved` | Evidence remains insufficient or contradictory | `failed`, active, reconciliation remains required |

The Admin RPC locks the task and referenced finalized attempt, verifies Admin
role/active state and evidence, inserts one reconciliation row, and updates
the task in one transaction. It must not update the attempt row.

An unresolved task may receive another reconciliation decision. Once a task has
been successfully reconciled, the ordinary reconciliation RPC rejects repeated
or reversing requests. Exceptional correction requires a separately authorized
and audited correction operation; it appends history and never overwrites prior
evidence.

Indexes:

- `(task_id, decided_at)`;
- `(attempt_id, decided_at)`;
- `(outcome, decided_at)`;
- `(decided_by, decided_at)`.

RLS is enabled with no browser-facing policies. Direct table privileges are
revoked from `PUBLIC`, `anon`, `authenticated`, and `service_role`. Records are
append-only and retained with their task/attempt evidence.

## 9. State transition and failure rules

```text
pending ──request duplicate──> existing pending task
pending ──Admin reject──> rejected (status NULL, inactive)
pending ──atomic Admin approve──> approved/queued/active

queued ──fenced claim──> processing
processing ──prepare──> prepared projection
prepared ──start──> started projection
started ──confirmed success──> synced/inactive
started ──confirmed provider failure──> retry_wait or permanent failed
started ──ambiguous result──> failed/active/reconciliation_required

failed/uncertain ──Admin confirmed_not_applied──> retry_wait or queued
failed/uncertain ──Admin confirmed_applied──> synced/inactive
failed/uncertain ──Admin unresolved──> failed/active/reconciliation_required
```

Permanent failure is not uncertainty:

- permanent `failed` has no active operation and no reconciliation requirement;
- it requires a finalized `confirmed_failure` or a separately defined terminal
  non-provider failure that cannot be retried;
- it cannot be automatically requeued;
- a new approved request is required for a new operation.

Uncertain failure:

- has operational status `failed` but `active_sync=true`;
- has `reconciliation_required=true`;
- retains active-operation ownership;
- clears the lease and claim token after the uncertain result is recorded;
- cannot be retried or replaced by a worker until Admin reconciliation.

## 10. Fenced worker RPC rules

Every worker mutation, including claim renewal, preparation, start, completion,
retry, permanent failure, and uncertain-outcome recording, must verify inside
the transaction:

1. task ID;
2. worker identity equals the recorded worker;
3. supplied claim token equals the stored token;
4. lease expiry is greater than the current database clock; and
5. task status and transition are currently eligible.

Lease expiry is not a static check constraint. The RPC locks the task and uses
the database clock at execution time. A stale worker receives no state change.

Duplicate claim attempts use row locking and the claimable partial index. Only
one claimant receives a valid token. A duplicate request with the same worker
and still-valid token is idempotent where the operation is explicitly designed
to be idempotent; it must not create a second attempt.

## 11. Crash recovery by boundary

### Before preparation

No attempt exists and no provider side effect can have begun. Recovery may leave
the task queued or requeue it after a failed claim, subject to the task lock.

### After preparation, before start

If the lease expires and the database has not recorded `started`, recovery may
finalize the reserved attempt as `not_attempted` only when the system can prove
the provider call did not begin. It then inserts the finalized attempt and
requeues safely in one transaction. If that proof is unavailable, outcome is
`uncertain` and Admin reconciliation is required.

### After start, before provider response

The provider may have accepted the write. Recovery must finalize the attempt as
`uncertain`, retain active-operation ownership, and require Admin
reconciliation. It must not automatically retry.

### After provider response, before database completion

If the response was durably captured and proves success or failure, the
application server may complete the fenced transaction with that outcome. If
the response is lost or ambiguous, the attempt is `uncertain`.

### After database completion

The finalized attempt and task transition are durable. A repeated worker call
must be rejected or return the already completed projection without inserting a
duplicate attempt. A later Admin reconciliation cannot rewrite the finalized
provider outcome.

## 12. RPC dependency map and transaction boundaries

### Application-server/Admin RPCs

- `request_integration_sync`: validates application/destination ownership and
  request key; returns existing task for duplicate request key.
- `approve_integration_sync`: one transaction for Admin check, ownership,
  payload/destination snapshots, hashes, approved idempotency, active lock,
  audit, and queue transition.
- `reject_integration_sync`: one transaction for Admin check, rejection audit,
  and null operational status.
- destination registry RPCs: Admin-only create/deactivate/update with target
  immutability after reference.
- `reconcile_integration_sync`: one transaction for Admin check, evidence,
  append-only reconciliation, and task transition.

### Worker RPCs

- `claim_integration_sync_tasks`;
- `renew_integration_sync_lease`;
- `prepare_integration_sync_attempt`;
- `start_integration_sync_attempt`;
- `complete_integration_sync_attempt`;
- `retry_integration_sync_task`;
- `fail_integration_sync_task`;
- `mark_integration_sync_outcome_uncertain`.

There is no public enqueue RPC. Approval is the queue transition. Any internal
helper must be non-public, idempotent, and unable to create work without an
approved task and complete snapshots.

## 13. Exact proposed privilege model

### Tables and RLS

RLS is enabled on all four integration tables. No direct browser-facing policy
is created. Direct table privileges are explicitly revoked from:

- `PUBLIC`;
- `anon`;
- `authenticated`;
- `service_role`.

RLS is defense in depth, not the primary privilege boundary. The design does
not assume that RLS blocks `service_role`; Supabase deployments may treat
`service_role` as an RLS-bypassing role. Therefore direct table grants remain
revoked, and callers use RPCs.

### Functions

Every privileged RPC is proposed as `SECURITY DEFINER`, owned by a trusted
non-login database owner. The final migration must verify the actual owner;
it must not assume a custom owner role exists. If the deployment uses
`postgres` as the function owner, that role remains an administrative/migration
identity and is never distributed to n8n.

Each function must set an empty/fixed `search_path`, use fully qualified object
names, validate all actor/ownership inputs, and avoid dynamic SQL unless
strictly allowlisted.

For every migration-0009 RPC:

- `PUBLIC`, `anon`, and `authenticated`: explicit `EXECUTE` revoke;
- `service_role`: explicit `EXECUTE` grant only for the functions the trusted
  application server needs;
- separate worker role: no grant unless separately provisioned and verified;
- internal helpers: no external grant.

The application server alone holds the `service_role` credential. Browser code
has no privileged RPC execution. n8n calls an allowlisted application-server
worker endpoint and receives no database credential. The endpoint accepts only
validated worker operations and never forwards arbitrary RPC names or Admin
operations.

The application server authenticates the user and derives the actor profile
UUID. Admin RPCs recheck `profiles.role = 'admin'` and `profiles.is_active` but
do not independently authenticate the user.

## 14. Open implementation dependencies

Before executable SQL is prepared, final review must resolve:

1. Exact request-idempotency key scope and approved-operation key encoding.
2. Exact canonical JSON serialization, null/string normalization, and hash
   implementation.
3. Source mapping for every Sheets payload field.
4. Whether `current_attempt_id` remains a non-FK live projection or a separate
   reserved-attempt structure is added.
5. Whether the optional append-only attempt-event table is needed for forensic
   phase history.
6. Provider guarantees for operation references, duplicate detection, and
   negative confirmation.
7. Exact RLS deployment posture and verified function owner.
8. Endpoint authentication and n8n credential-manager configuration.
9. Retention/redaction rules for payloads, provider references, and evidence.
10. Final audit action mapping using only migration-0007 actor types and its
    action whitelist.

## 15. Final-review checklist

- [ ] v1.0 remains unchanged.
- [ ] Attempt history contains only finalized immutable attempts.
- [ ] Task projections include all four current-attempt fields.
- [ ] `reconciliation_outcome` is absent from attempt history.
- [ ] Attempt insertion and task transition are one transaction.
- [ ] Reconciliation insertion and task transition are one transaction.
- [ ] Request and approved-operation idempotency are separate.
- [ ] Duplicate approvals cannot create or redirect work.
- [ ] Destination and integration key consistency is FK-enforced.
- [ ] All four tables have RLS enabled and no browser table policies.
- [ ] Direct table privileges are revoked from all listed roles, including
      `service_role`.
- [ ] RPC execution grants are explicit and service-role use is application
      server-only.
- [ ] Lease expiry is checked in every fenced worker RPC.
- [ ] Permanent and uncertain failure constraints are distinct.
- [ ] All five crash boundaries have safe behavior.
- [ ] Migration-0007 actors and migration-0008 claim-token protections remain
      compatible.
- [ ] Migration 0009 remains between migrations 0008 and 0010.

## 16. Status

**DESIGN PROPOSAL — READY FOR FINAL REVIEW**

This revision does not approve the design. No migration 0009, executable SQL,
database connection, Supabase change, application change, environment change,
Git staging, or Git commit was performed. The original v1.0 document remains
unchanged.
