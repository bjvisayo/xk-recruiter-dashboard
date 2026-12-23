# XK Recruiter Dashboard — Phase 1.3 Implementation-Readiness Review

## 1. Purpose and scope

This document reviews `docs/application-deletion-phase-1.2-database-architecture.md` before the first application-deletion migration is designed. It resolves the remaining readiness questions around tombstones versus anonymisation, circular execution foreign keys, executor trust, migration dependency order, and implementation readiness.

This is a read-only review. No SQL was written or executed, no database was accessed, and no application-deletion workflow was implemented.

## 2. Repository baseline and evidence labels

The starting Git state was:

```text
 M src/server/applications/actions.ts
?? docs/application-deletion-phase-1-retention-matrix.md
?? docs/application-deletion-phase-1.1-architecture-decisions.md
?? docs/application-deletion-phase-1.2-database-architecture.md
?? docs/application-deletion-technical-design-review.md
?? supabase/migrations/0018_application_deletion_workflow.sql
```

The Phase 1.3 target was absent. The modified source file, prior untracked documents, and untracked `0018` draft are pre-existing and were preserved.

- **VERIFIED** — directly supported by repository files.
- **INFERRED** — technical conclusion from verified schema/code.
- **UNVERIFIED** — requires production, provider, deployment, or legal evidence.
- **RECOMMENDATION** — proposed treatment.
- **DESIGN DECISION** — selected architecture for future review.

The key evidence is:

- `docs/application-deletion-phase-1.2-database-architecture.md`.
- `docs/application-deletion-phase-1-retention-matrix.md` and Phase 1/1.1 documents.
- Migrations `0004`–`0018`, with `0018` treated as an unapproved, unverified draft.
- `0004` application creation and uniqueness, `0005` CV/answers/consent, `0006` assessments/overrides, `0007` history/audit, `0008` processing, `0009` integration, `0010` email, `0012`/`0015` dashboard reads.
- `src/lib/auth/server.ts`, `src/lib/supabase/privileged-server.ts`, application server actions/queries/assignment, dashboard routes, and integration server code.

## 3. Tombstone versus anonymisation decision

### 3.1 Distinction

These are separate concepts:

| Concept | Meaning | What it does not mean |
|---|---|---|
| Restricted application tombstone | The application UUID and the minimum structurally required row remain so restrictive foreign keys, audit references, idempotency, and deletion history remain valid. Ordinary application reads are denied. | It is not automatically anonymisation. A row retaining `candidate_id`, job identifiers, or personal fields may still be identifying. |
| Application-linked anonymisation | Application-specific personal fields and derived content are removed or transformed so the retained application/evidence cannot unnecessarily identify or describe the candidate. | It does not erase the shared candidate profile or prove external Storage/provider deletion. |
| Shared candidate preservation | `candidates` and candidate-level profile data remain intact, including when the deleted application is the candidate’s only application. | It does not require every historical application relationship to remain publicly visible. |
| Relationship removal/minimisation | The link between candidate and deleted application is removed, replaced, or retained in a restricted evidence structure. | It cannot be done casually because `applications.candidate_id` and many child records use restrictive FKs. |

**VERIFIED:** `applications.candidate_id → candidates.id ON DELETE RESTRICT`; `applications` also has restrictive job/version/profile FKs. `application_answers`, `consent_records`, assessments, histories, processing jobs, integration tasks, and email tasks reference applications with restrictive behavior.

**DESIGN DECISION T-001:** retain an application tombstone with its stable UUID and minimum referential/audit fields, but do not describe the retained row as anonymised until application-linked personal fields and derived content have been treated according to the approved retention matrix. Hiding a row, revoking access, or retaining a candidate foreign key is not anonymisation.

### 3.2 Proposed field treatment

| Application field/relationship | Proposed treatment | Rationale and remaining decision |
|---|---|---|
| `id` | Preserve unchanged. | Required by child FKs, audit, execution, and external evidence. |
| `candidate_id` | Retain initially under `ON DELETE RESTRICT`, but expose only through approved admin/audit projections. | Removing it would require re-homing or redesigning restrictive child references. Whether the linkage itself is acceptable in retained evidence requires legal/compliance approval. |
| `job_id`, `applied_job_version_id` | Retain or replace with restricted evidence only after dependency review. | They preserve historical context and support restrictive composite FKs; they may reveal application context. Do not remove them merely to simplify cleanup. |
| `application_ref` | Preserve if approved as non-sensitive, or replace with a stable non-sensitive tombstone reference. | Must remain unique and must never be reused. |
| `assigned_recruiter_id`, `created_by` | Clear or minimise if staff attribution is not required; preserve only in restricted audit evidence where justified. | Profiles must not be deleted; assignment/history FKs are restrictive. |
| `source_details`, `withdrawal_reason` | Redact/delete free text; retain only a non-sensitive category/timestamp if justified. | Free text may contain candidate information. Existing status consistency must remain valid. |
| CV paths, filenames, extracted text, answers, assessment narrative | Delete or redact only after external and FK dependencies are resolved. | Database row removal is not Storage removal; assessment JSON can retain CV-derived data. |
| Consent/history/override evidence | Retain minimally or review for controlled minimisation. | Existing append-only/immutability protections and legal purpose prevent casual deletion. |

### 3.3 What must remain for referential integrity

The initial design should preserve:

- application UUID;
- candidate/job/job-version references until a reviewed alternative evidence model exists;
- request, execution, audit, history, and child records required by restrictive foreign keys;
- any staff/profile references needed to preserve valid historical records.

The design may clear application-owned personal fields only through controlled, policy-approved operations. It must not weaken `ON DELETE RESTRICT` constraints or add cascading deletes.

### 3.4 Legal and technical decisions still required

**UNRESOLVED / LEGAL:** whether retaining candidate linkage, consent evidence, assessment outcomes, override reasons, history actor identities, email delivery evidence, or integration reconciliation evidence is justified, and for how long. No retention period is established by the repository.

**UNRESOLVED / TECHNICAL:** whether immutable records can be minimised in place without invalidating their evidentiary role, or whether they must remain restricted and inaccessible to ordinary users. This needs a field-level policy and a controlled operation design before migration authoring.

## 4. Circular execution foreign keys

### 4.1 Relationship

The proposed architecture contains two directions:

- `application_deletion_requests.execution_id → application_deletion_executions.id`.
- `application_deletion_executions.request_id → application_deletion_requests.id`.

Both should remain `ON DELETE RESTRICT`. Neither record should be deleted as a cleanup shortcut.

### 4.2 Safe creation order

The future migration sequence is:

1. Add application lifecycle columns/checks. Add `deleted_by_request_id` as nullable without its FK, or defer the column.
2. Create `application_deletion_requests` with its primary key and `application_id → applications.id ON DELETE RESTRICT`.
3. Add request constraints, including the exact open-request partial unique index, after the table exists.
4. Create `application_deletion_executions` with `request_id → application_deletion_requests.id ON DELETE RESTRICT` and `application_id → applications.id ON DELETE RESTRICT`.
5. Add `application_deletion_requests.execution_id → application_deletion_executions.id ON DELETE RESTRICT` after the execution table exists. Keep it nullable because a pending request has no execution.
6. Create immutable execution-event, audit, and reconciliation tables with restrictive FKs to request, execution, application, and profiles as required.
7. Add `applications.deleted_by_request_id → application_deletion_requests.id ON DELETE RESTRICT` after the request table exists.
8. Validate/backfill only approved existing completed relationships, then add consistency checks ensuring request/application/execution IDs agree.

This order avoids a DDL circular-reference failure while preserving both directions. A nullable FK is required because a request exists before execution is claimed. Finalisation locks all three rows, verifies `request.application_id = execution.application_id = application.id`, sets the links and completion fields in one transaction, and never deletes a referenced row.

### 4.3 Remaining FK risk

**READY FOR MIGRATION DESIGN:** the circular dependency has a safe creation order.

**UNVERIFIED:** whether any deployment has already applied the untracked `0018` draft. Migration history must be checked before choosing whether a reviewed migration can use number `0018` or must continue at a later number.

## 5. Executor authentication and trust boundary

### 5.1 Current verified capability

`src/lib/auth/server.ts` obtains the authenticated Supabase user and resolves an active `profiles` row through `read_profile_for_auth_user`. `src/lib/supabase/privileged-server.ts` creates a server-only Supabase client using `SUPABASE_SERVICE_ROLE_KEY`.

**VERIFIED limitation:** a privileged RPC receiving `p_actor_profile_id` cannot, by that parameter alone, cryptographically prove which human initiated the call. The current server action pattern is a server-side trust boundary, not a database-verifiable human identity channel.

### 5.2 Human-initiated operations

Human request/approve/reject/cancel/recovery operations must follow this chain:

1. Browser submits to a Next.js server action or route; it does not call privileged RPCs directly.
2. The server obtains the authenticated Supabase session/user and derives the profile via `read_profile_for_auth_user`.
3. The server validates `is_active`, role, and—where applicable—application assignment and separation of duties.
4. The server passes the derived profile ID and a server-generated operation correlation/idempotency key to a narrowly scoped RPC.
5. The RPC independently validates active profile, role, request/application state, assignment, reviewer separation, and concurrency under locks.
6. The operation is audited with actor ID, event, timestamp, and bounded reason.

The explicit remaining assumption is that the server-only route correctly binds the authenticated session to the profile ID before invoking the privileged RPC. If the deployment needs database-verifiable identity rather than server-bound identity, it must provide a connection/auth mechanism that carries the authenticated identity into the database; none is verified in this repository.

### 5.3 Executor-initiated operations

The executor is not a human admin and must not use a caller-supplied profile ID as authority. It requires a separately managed trusted execution identity:

- **RECOMMENDATION:** run a short-lived, server-only executor under a dedicated deployment identity or narrowly scoped service-role connection. Store credentials only in Vercel/server secret storage or an equivalent protected secret manager; never in browser bundles, repository files, logs, or n8n workflow data.
- Execution RPCs must be revoked from `PUBLIC`, `anon`, and `authenticated`, then granted only to the trusted executor connection/role available in the verified deployment model.
- The executor supplies a worker identity only as a correlation value; the database validates it through the trusted connection, an issued execution lease, and a claim token. A free-text worker string is never authorization.
- The database creates the claim token and lease. Every stage/outcome RPC checks execution ID, request/application IDs, token, lease expiry, state, and expected stage sequence.
- An expired lease does not authorize the old worker to continue. The old worker’s completion is rejected; a new attempt must reconcile any external uncertainty before proceeding.

**UNVERIFIED:** the repository does not establish a dedicated executor runtime, Vercel timeout behavior, n8n credential scope, or a safe way for n8n to invoke only these RPCs. General possession of a Supabase service-role credential is not sufficient executor authentication and must not be delegated to browser code or n8n.

### 5.4 Infrastructure readiness

**REQUIRES PRODUCTION/OPERATIONS VERIFICATION:** Vercel Free and n8n trial/free infrastructure have not been verified as suitable for a reliable long-running destructive executor. Before enabling execution, verify timeout limits, retries, overlapping invocations, secret storage, network access, observability, lease renewal, crash recovery, and provider reconciliation. Until then, destructive execution remains disabled.

## 6. Migration dependency sequence

### M0 — deployment and data preflight

Before any migration is designed for execution:

- inspect migration history in every environment;
- establish whether any `0018` draft variant exists in a database;
- identify duplicate candidate/job rows;
- identify existing application lifecycle/tombstone rows;
- inspect all open processing/email/integration work;
- obtain legal/compliance retention decisions;
- verify actual Storage/provider/worker capabilities.

**Gate:** no data or deployment ambiguity remains that could make a constraint/index migration unsafe.

### M1 — application lifecycle and uniqueness

Dependencies: M0; no request table required for the lifecycle column.

Objects/order:

1. Add non-null lifecycle marker with default `active` and valid state check.
2. Add `deleted_at` and nullable `deleted_by_request_id` without its FK, or defer the latter.
3. Preflight duplicates and classify rows.
4. Replace `applications_candidate_job_key` with the partial unique index `WHERE deletion_state <> 'deleted'`.
5. Add lifecycle/tombstone indexes and consistency checks.

Compatibility: application creation must continue working during deployment; if application servers deploy separately, the lifecycle column/default must be backward-compatible before the constraint is changed. No new application may be created until the index is valid.

### M2 — request, audit, and human RPC foundation

Dependencies: M1 lifecycle and approved human trust boundary.

Objects/order:

1. Create deletion requests with application/requester FKs and separate decision/rejection actor fields.
2. Add the exact open-request partial unique index over `pending`, `approved`, `executing`, `blocked`, `failed`.
3. Create append-only request audit events and immutable event triggers.
4. Create request/approve/reject/cancel/history RPCs with safe `search_path`, fully qualified names, role/assignment checks, and grants.
5. Add execution FK columns only as nullable until both request and execution tables exist.
6. Add `requests.execution_id` FK after executions exist; later add `applications.deleted_by_request_id` FK.

Compatibility: server actions must not assume execution exists until the RPC contract is deployed. No destructive operation is enabled in M2.

### M3 — execution parent, immutable event ledger, and trusted grants

Dependencies: M2, verified executor identity and lease model.

1. Create execution parent with restrictive request/application FKs.
2. Create immutable execution event table with event idempotency/sequence constraints.
3. Add claim, stage-event, block, retry, reconcile, recovery, and lease RPCs.
4. Revoke execution functions from ordinary roles and grant only to the verified trusted executor boundary.
5. Add `requests.execution_id → executions.id` and application tombstone request FK if not already added.

No external deletion capability is enabled by M3.

### M4 — existing-path guards

Dependencies: M1 lifecycle and M2 request semantics; worker/application deployments must be compatible.

Update/redeploy, without changing protected files in this review:

- `create_application` to avoid resurrection and use active-only uniqueness;
- dashboard lists/details/metrics to apply the state visibility matrix;
- status, assignment, assessment, override, processing, email, and integration RPCs to allow only `active`/`deletion_pending` for ordinary operations;
- worker completion/retry paths to check claim token and lifecycle/generation;
- ordinary routes to return no data for non-visible states;
- admin deletion-history read projection.

Unsafe window: if M1 is applied before all writers understand the lifecycle marker, new work may be created after approval. Use backward-compatible guard deployment or a maintenance/feature gate before allowing approvals.

### M5 — retention/minimisation and Storage adapter

Dependencies: legal field policy, FK dependency plan, verified Storage/provider APIs, and worker integration.

Add only approved controlled operations for CV/answers, assessment-derived content, histories, email, integration evidence, and any immutable-record minimisation. Add the server-only Storage adapter and external reconciliation integration only after capabilities are verified. Unknown outcomes must leave the request blocked.

### M6 — finalisation and execution enablement

Dependencies: M1–M5, automated tests, provider verification, recovery drills, and rollout approval.

Add the finaliser that independently derives required-stage success from immutable events, performs the approved cleanup transaction, sets the application to `deleted`, and records completion. Enable destructive execution only after the full lifecycle is staged and tested.

### Migration readiness conclusion

The dependency order is technically feasible. Remaining unsafe windows are:

- the interval between lifecycle/index deployment and all writers enforcing the state matrix;
- the interval between request/execution schema creation and trusted executor grants;
- any finalisation deployment before Storage/provider outcomes are verifiable;
- any deployment where migration-history state for `0018` is unknown.

These require feature flags, compatibility deployment, or a controlled maintenance window—not a schema shortcut.

## 7. Remaining blockers and approvals

| Area | Classification | Blocker |
|---|---|---|
| Tombstone structure and active-only uniqueness | **Ready for migration design** | Final field-level retention/legal decision still affects whether candidate/job references remain in the tombstone. |
| Circular request/execution/application FKs | **Ready for migration design** | Use nullable columns and ordered FK additions; deployment history still must be verified. |
| Human actor binding | **Requires architecture/security decision** | Current privileged RPC pattern cannot independently prove the human identity from a supplied profile ID; server-session binding must be explicitly accepted or a stronger identity channel designed. |
| Executor identity and credentials | **Requires production/operations verification** | Dedicated executor runtime, secret storage, role/grant model, and invocation channel are absent from repository evidence. |
| Immutable record minimisation | **Requires legal/compliance approval** | No approved retention period or field-level legal basis exists. |
| Assessment cleanup | **Requires legal/compliance and technical approval** | Raw/narrative content may be candidate-derived; safe treatment must preserve required evidence and satisfy restrictive FKs. |
| Storage deletion | **Requires production/provider verification** | Bucket, object mapping, authorization, idempotency, and outcome semantics are unverified. |
| Email/Sheets reconciliation | **Requires provider verification** | External deletion/recall and uncertain-outcome behavior are not implemented or verified. |
| Worker fencing/recovery | **Requires production/operations verification** | Worker source/deployment is absent; database RPCs alone do not prove stale-worker behavior. |
| Migration number strategy | **Requires deployment verification** | The workspace shows `0018` untracked, but that does not prove no environment applied it. |

## 8. Implementation-readiness verdict

### Area classifications

- **Ready for migration design:** lifecycle states, active-only uniqueness predicate, request/execution FK creation order, open-request uniqueness, restrictive FK policy, and high-level RPC responsibilities.
- **Requires an architecture decision:** acceptance of the server-session human-identity trust boundary, exact tombstone relationship fields, controlled immutable-record minimisation mechanism, and executor deployment identity.
- **Requires legal/compliance approval:** retention/minimisation of consent, assessment decisions/narrative, overrides, status/assignment history, activity logs, email evidence, and integration evidence.
- **Requires production/provider verification:** migration history, Storage, worker runtime, Vercel/n8n suitability, email provider behavior, Google Sheets operations, exports, backups, and external retention.

### Final verdict

**The first migration can be designed at the architecture level, but implementation-ready SQL is not yet approved.** The schema dependency order and core lifecycle/uniqueness design are sufficiently resolved to draft a reviewed migration specification. Destructive execution and finalisation remain blocked until the executor trust boundary, legal retention treatment, Storage/provider capabilities, deployed worker behavior, and migration-history state are verified and approved.

The next safe step is a migration design review containing preflight queries, exact DDL, RPC signatures, grants, state constraints, event-derived finalisation checks, and compatibility deployment gates. It must remain a design artifact until those blockers are closed.

## 9. Consistency checks performed

- The application state matrix distinguishes ordinary `active`/`deletion_pending` access from admin-only approved context and hidden blocked/in-progress/deleted states.
- Request `failed` maps to application `deletion_blocked`; retry requires reconciliation and a new execution attempt.
- Circular FKs use nullable columns and ordered constraint creation with `ON DELETE RESTRICT`.
- Executor authority is separate from human admin authority; profile IDs are not treated as proof by themselves.
- Migration sequence does not assume `0018` was applied.
- No Storage/provider timeout is treated as success.
- Candidate preservation, no resurrection, restrictive FKs, and no cascade deletion remain intact.
