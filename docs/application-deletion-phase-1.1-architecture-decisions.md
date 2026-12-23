# XK Recruiter Dashboard — Phase 1.1 Architecture Decisions

## Purpose and decision scope

This document resolves four architecture questions raised by the Phase 1 application-deletion dependency and retention review:

- Issue A — candidate linkage and reapplication.
- Issue B — immutable records and deletion requirements.
- Issue C — assessment data and candidate-derived content.
- Issue D — processing workers and external execution safety.

This is a read-only architecture decision record. It does not implement deletion, modify migrations, change application code, apply SQL, or verify production behavior. The untracked `supabase/migrations/0018_application_deletion_workflow.sql` is treated as an unapproved draft only.

Evidence labels used below:

- **VERIFIED** — directly supported by repository evidence.
- **INFERRED** — a technical conclusion derived from verified evidence.
- **UNVERIFIED** — requires production, provider, deployment, or legal evidence.
- **RECOMMENDATION** — proposed design, not existing behavior.

## Repository state and evidence basis

The baseline inspection showed:

```text
 M src/server/applications/actions.ts
?? docs/application-deletion-phase-1-retention-matrix.md
?? docs/application-deletion-technical-design-review.md
?? supabase/migrations/0018_application_deletion_workflow.sql
```

The modified actions file, prior review documents, and untracked `0018` draft predate this document and were left untouched. Migrations `0001`–`0017` were inspected as protected files; no migration was changed or applied.

The evidence set includes:

- `docs/application-deletion-phase-1-retention-matrix.md`.
- `docs/application-deletion-technical-design-review.md`.
- Existing architecture, PRD, TRD, and implementation-plan documents.
- Migrations `0004`–`0018`.
- `src/lib/auth/server.ts`, `src/lib/supabase/privileged-server.ts`.
- `src/server/applications/{queries,actions,assignment,recruiter-queries}.ts`.
- Application dashboard routes/components.
- `src/server/integration-sync/{approval-server,source-adapter}.ts`.
- Existing tests and `package.json`.

## Current implementation baseline

### Verified

- `applications` is separate from `candidates`; `applications.candidate_id` references `candidates.id` with `ON DELETE RESTRICT` (`0004`).
- The current application uniqueness constraint is `applications_candidate_job_key UNIQUE (candidate_id, job_id)` (`0004`).
- The main creation path is `public.create_application(...)` in `0004`; it resolves or creates a candidate by normalized email and inserts the application. The unique constraint is the final database duplicate safeguard.
- The dashboard list/detail RPCs in `0012`/`0015` do not have a deletion-state predicate because the tracked schema has no deletion state.
- The untracked `0018` draft adds a separate `deletion_state` to applications but does not replace the existing `(candidate_id, job_id)` unique constraint.
- Current application server actions use `requireActiveProfile()` and a server-only privileged Supabase client. They do not constitute database-level deletion authorization by themselves.
- No tracked source implements CV Storage upload, signed URL creation, signed URL access, or object deletion. Documentation mentions private Storage, but deployment capability is unverified.
- No tracked worker runtime exists for processing, email, or integration claims. The repository contains database queue RPCs and integration approval code only.

### Not verified

- Whether the untracked `0018` file has ever been applied in any environment.
- Production Storage bucket names/policies.
- Deployed worker runtime and cancellation behavior.
- n8n credentials/workflows and whether they can safely invoke a controlled executor.
- Google Sheets row-deletion/redaction capability.
- Legal/compliance retention obligations.

## Issue A — Candidate linkage and reapplication

### A1. Current uniqueness and creation behavior

**VERIFIED:** `0004_candidates_and_applications.sql` defines:

```text
CONSTRAINT applications_candidate_job_key UNIQUE (candidate_id, job_id)
```

`public.create_application(...)` is the repository-defined application creation RPC. It looks up or creates a candidate using normalized email and inserts the application. The unique constraint prevents a second application for the same candidate/job pair regardless of status or history. The application table also has a unique `application_ref`.

The following repository paths depend on the one-application-per-candidate/job assumption:

- `create_application` inserts the application under the unique constraint.
- `validate_application_job_version` validates the application/job-version relationship.
- Dashboard list/detail RPCs query one application row and its application-scoped histories/assessments.
- `read_integration_sync_approval_source` and `approve_integration_sync` identify one application for an integration task.
- `processing_jobs` and assessment numbering are application-scoped, not candidate/job-history-scoped.
- Existing types and routes use one `application_id` as the navigation identity.

**VERIFIED:** no repository code explicitly searches for a prior deleted application because deleted state is not in the protected migrations. **INFERRED:** existing reporting and integration code can support multiple historical applications by ID, but application creation needs a deliberate policy change to distinguish active duplicates from historical tombstones.

### A2. Options

#### Option A — retain the current global unique constraint

Under this option, a deleted tombstone continues to occupy `(candidate_id, job_id)`.

- **Integrity:** strongest protection against duplicate historical rows and simplest current behavior.
- **Migration complexity:** none for uniqueness, but it cannot satisfy the agreed reapplication requirement.
- **Creation compatibility:** fully compatible with `create_application`.
- **Multiple deleted histories:** impossible for the same candidate/job.
- **Reporting:** simple and historically unambiguous.
- **Limitation:** a legitimate new application for the same job cannot be created after deletion.

**Decision:** reject. It conflicts with the approved reapplication policy.

#### Option B — replace the global constraint with a partial unique index on active applications

Introduce a deletion lifecycle marker, such as a separate `deletion_state`, and enforce uniqueness only where the application is active. The conceptual index would be illustrative only:

```sql
-- Illustrative design, not approved or executed.
CREATE UNIQUE INDEX applications_active_candidate_job_uq
  ON public.applications (candidate_id, job_id)
  WHERE deletion_state = 'active';
```

The existing table constraint would need to be removed or transformed because a normal unique constraint cannot coexist with the desired reapplication behavior.

- **Integrity:** prevents duplicate active applications while allowing historical deleted tombstones.
- **Migration complexity:** requires a controlled migration, preflight for existing duplicates, a state column/check, index replacement, and updates to application creation/read/reporting paths.
- **Creation compatibility:** `create_application` can remain structurally compatible if it relies on the database constraint; it must also reject or avoid deleted-state rows when resolving existing applications.
- **Multiple deleted histories:** permitted. Each tombstone retains a stable UUID and unique application reference; a new active row occupies the candidate/job pair. Historical reporting must filter active versus deleted explicitly.
- **Reporting:** all ordinary counts/searches must filter `deletion_state = 'active'`; audit views may show multiple tombstones.
- **Risks:** partial-index semantics must be consistently mirrored in functions, test fixtures, exports, and any query that assumes one row; application creation must not accidentally resurrect or reuse a tombstone.

**Decision:** recommended, subject to migration preflight and production data verification.

#### Option C — retain the constraint and create a new candidate/job identity or replacement application model

This would preserve the current constraint by representing reapplications through a new candidate or a separate application-history table.

- **Integrity:** could preserve current application uniqueness but would violate the shared-candidate model or introduce a second application identity model.
- **Migration complexity:** high; requires changing candidate matching, reporting, assessments, consent, and integration relationships.
- **Creation compatibility:** poor; `create_application` would require substantial behavior changes.
- **Multiple deleted histories:** possible only in the new model, increasing reporting complexity.
- **Risk:** encourages duplicate candidate profiles or breaks the policy that candidate profiles are shared.

**Decision:** reject. It is materially more complex and undermines the existing candidate/application separation.

### A3. Recommended decision

**A-001 — Use a separate deletion lifecycle marker and replace the global candidate/job uniqueness rule with an active-only partial unique index.**

The application UUID remains the audit/tombstone identity. A new active application may use the same candidate/job pair only after the former application has reached the deleted state. Multiple deleted tombstones are allowed and must never be treated as active applications.

The future migration must:

1. Preflight existing data for duplicate candidate/job rows and any existing deletion markers.
2. Add and constrain the lifecycle marker before changing uniqueness.
3. Replace the normal unique constraint atomically/transactionally according to the migration tool's supported DDL behavior.
4. Update `create_application` to rely on the active-only constraint and avoid returning/reusing deleted rows.
5. Update dashboard metrics, list/detail, processing, assessment, integration, exports, and tests to distinguish active rows from tombstones.
6. Preserve a stable, non-sensitive tombstone application reference and UUID.

This is a design decision only; no index or constraint was changed here.

## Issue B — Immutable records and deletion requirements

### B1. Immutability evidence

| Record type | Update/delete protection | Personal/application fields | FK dependencies | Decision |
|---|---|---|---|---|
| `consent_records` | `guard_consent_record_immutability` blocks updates/deletes; direct table access is revoked in `0005`. | Candidate/application IDs, consent type/basis/policy, capture method, declarer, timestamps. | Candidate and application FKs are `RESTRICT`; declarer is `SET NULL`. | **B-001:** preserve only the minimum legally justified evidence. Do not disable the trigger. If minimisation is necessary, use a new controlled, audited anonymisation mechanism or a separate evidence projection; require legal/compliance approval. |
| `assessment_overrides` | `assessment_overrides_prevent_change` protects update/delete; table grants are restricted; `0016` adds idempotency. | Application/assessment IDs, decision, free-text reason, deciding profile, timestamp, idempotency key. | Composite assessment/application FK and `decided_by` profile FK are `RESTRICT`. | **B-002:** retain immutable decision evidence where justified; do not rewrite/delete rows casually. Redaction requires a narrowly scoped, audited mechanism or a new minimised projection, not trigger disabling. |
| `application_status_history` | `history_audit_prevent_change` protects history/audit records; operation helpers append rows. | Application ID, status transitions, free-text change reason, actor ID, timestamp. | Application and changed-by profile FKs are `RESTRICT`. | **B-003:** retain a minimal lifecycle audit record; redact/anonymise free text or actor projection only through an approved append-only-compatible design. Ordinary reads must hide deleted application details. |
| `assignment_history` | Same history/audit immutability helper; records are append-only by supported operations. | Application ID, recruiter IDs, changed-by ID, free-text reason, timestamp. | Application and all profile IDs are `RESTRICT`. | **B-004:** retain only justified assignment evidence; minimise identity exposure in deletion/admin views. Do not delete rows merely to hide a tombstone. |
| `activity_logs` | Existing audit helper inserts records; `history_audit_prevent_change` protects history/audit changes; table grants are restricted. | Actor, entity ID/type, summary, metadata JSON, timestamps. Metadata and summary can contain personal data. | Actor profile FK is `RESTRICT`; entity ID is logical, not an FK. | **B-005:** retain minimal security/deletion evidence with an allow-listed metadata schema. Existing records require review; revoking access does not remove stored data. |
| `integration_sync_attempts` / `integration_sync_reconciliations` | `integration_sync_prevent_history_change` protects attempt/reconciliation history; task snapshots are guarded after approval. | Provider references, row locators, spreadsheet IDs, evidence summaries, snapshots/hashes, admin IDs. | Restrictive task/attempt/destination/admin FKs. | **B-006:** retain sanitized provider outcome evidence; reconcile unresolved operations. Do not mutate existing history to erase an application. |
| `email_dispatch_intents` | Parent and identity triggers prevent reassignment/deletion and preserve dispatch history. | Provider message ID, task ID, attempt keys, reconciliation metadata, errors. | Email-task FK is `RESTRICT`. | **B-007:** retain minimal delivery evidence and redact unnecessary metadata; uncertain outcomes require reconciliation. |
| Untracked `application_deletion_audit` draft | Draft revokes grants but has no append-only trigger and allows broad JSON categories. | Request/application IDs, reasons, actor IDs, outcomes, removed categories. | Draft uses restrictive request/application/profile FKs. | **B-008:** future audit records must be append-only by database trigger, bounded, allow-listed, and free of CV text, signed URLs, credentials, candidate fields, or provider payloads. |

### B2. Consistent immutable-record approach

The repository supports append-only evidence, not arbitrary redaction. A consistent design must distinguish two cases:

1. **Existing immutable records:** do not disable protections or perform broad in-place updates. Retain only when a documented legal/security/operational purpose exists. If personal-data minimisation is required, use a narrowly controlled database operation with explicit actor/service authorization, field allow-list, before/after audit evidence, and a proof that the resulting record still satisfies its evidentiary purpose. This is a high-risk design requiring separate review.
2. **New deletion audit records:** design them from the start as minimal, append-only records with sanitised reason/error fields and category codes rather than copying source data.

**RECOMMENDATION:** prefer preserving immutable records in a restricted audit store only where justified, and prevent them from appearing in ordinary application views. Do not claim that access revocation equals anonymisation. Legal/compliance review must decide which existing records are necessary before any irreversible treatment.

## Issue C — Assessment data and candidate-derived content

### C1. Field classification

| Assessment field/group | Content and identity risk | Protection/dependencies | Recommended treatment |
|---|---|---|---|
| `id`, `application_id`, `assessment_number`, `created_at`, `started_at`, `completed_at`, status | Assessment identity and operational timeline; application ID is an indirect candidate link. | Assessment/application FK `RESTRICT`; unique application/number; status/timestamp checks. | **RETAIN_MINIMAL_AUDIT** only if required; otherwise keep inaccessible with the tombstone until a reviewed retention operation exists. |
| `cv_version_id`, `job_version_id` | Direct CV and job-version references. | Composite FKs to CV/application and application/job version are `RESTRICT`. | **VERIFY_BEFORE_DECISION**. Do not delete CV metadata while this reference remains. Prefer a minimised provenance record or a controlled null/replacement design only after dependency review. |
| `provider`, `model_name`, `prompt_version`, `output_schema_version`, `calculation_version` | Model/provenance metadata; usually operational, but can identify a processing event when linked to application ID. | No personal-content trigger; assessment update/delete guards exist. | **RETAIN_MINIMAL_AUDIT** if needed for reproducibility/compliance; remove unnecessary linkage from ordinary views. |
| Thresholds and numeric scores | Candidate-related decision evidence; score can be personal data when linked to application. | Included in dashboard and integration approval projections. | **VERIFY_BEFORE_DECISION**. Retain an anonymised outcome only if recruitment audit requires it; otherwise **ANONYMISE**/remove. |
| `provider_recommendation`, `ai_recommendation`, `requires_human_review`, disagreement flags | Candidate decision and review status. | Recommendation checks; override/integration paths consume recommendation. | **RETAIN_MINIMAL_AUDIT** only where justified; hide from ordinary deleted-application views. |
| `criterion_results` | Criterion-level evaluation, potentially quoting CV evidence. | JSON content is stored in assessments; no content sanitisation routine. | **DELETE** or **REDACT** candidate-derived text. Preserve only an approved aggregate/minimal audit outcome. |
| `strengths`, `gaps`, `missing_information`, `screening_questions` | Likely CV-derived narrative and candidate-specific gaps/answers. | JSON fields can be projected to integrations; no safe anonymisation guarantee. | **DELETE/REDACT** unless a documented purpose permits a minimised aggregate. Never copy to deletion audit. |
| `raw_output` | Provider response may contain full extracted CV, prompts, candidate data, or sensitive model output. | No repository guarantee that content is safe; assessment delete/update is guarded. | **DELETE** or **REDACT** through a reviewed controlled mechanism. This is not harmless because it is AI-generated. |
| `error_code`, `error_summary` | Operational failure information; summary may echo CV text/provider responses. | Length checks only; processing jobs have similar error fields. | Keep bounded error codes; **REDACT/DELETE** summaries containing personal or provider-sensitive data. |
| Assessment overrides: decision/reason/actor/timestamps | Human decision evidence plus free-text rationale; reason may contain candidate data. | Immutable override trigger and restrictive FKs. | **RETAIN_MINIMAL_AUDIT** for decision/actor where justified; review/redact reason only through an approved append-only-compatible route. |
| Processing output referenced by assessment/CV rows | Extracted text, model output, and failure data may persist outside assessment JSON. | `processing_jobs` references application/CV/assessment; no worker source verifies payload sanitisation. | **DELETE/REDACT** content; **RECONCILE** active jobs first. Worker behavior is unverified. |

### C2. Assessment decision

**C-001 — Separate candidate-derived content from provenance and decision evidence.**

The safe future design should preserve, only where justified:

- bounded operational provenance such as provider/model/version and timestamps;
- a minimal, anonymised decision outcome if a legitimate audit purpose requires it;
- sanitized error codes and execution outcome;
- immutable human-override evidence only to the extent approved by policy.

It should remove or redact:

- raw provider output;
- extracted CV text copied into criterion results, strengths, gaps, missing information, or screening content;
- unnecessary assessment explanations and free-text override reasons;
- candidate identity from any new deletion audit record.

This must not be implemented by disabling assessment immutability. Because existing assessment rows have restrictive references and protected mutation paths, Phase 2 must choose between a controlled, explicitly authorised minimisation operation and retaining a restricted immutable record. The choice requires legal/compliance and product approval.

## Issue D — Processing workers and external execution safety

### D1. Verified states and safeguards

#### CV extraction and assessment processing

**VERIFIED:** `processing_jobs.status` permits `queued`, `processing`, `retry_wait`, `completed`, `needs_manual_review`, and `failed`. `processing` requires worker/lease fields and claim token. `0008` provides claim, lease-renewal, completion, retry, failure, and expired-lease recovery RPCs.

- `queued` / `retry_wait`: potentially safe to cancel only through a future database operation that prevents later claim.
- `processing`: active or potentially active work; requires worker fencing and provider-outcome handling.
- `needs_manual_review`: not necessarily active external work, but may retain sensitive output and must be classified before cleanup.
- `completed` / `failed`: terminal operational evidence; content still requires retention review.
- Expired leases: not proof that provider work stopped; recovery can reset database state but cannot undo a submitted provider request.

**RECOMMENDATION:** after approval, prevent new enqueue/claim for the application, cancel claimable jobs, fence active workers by application/deletion generation, and block completion until active provider calls are known to be safe or reconciled. A stale worker must fail when its claim token or deletion generation is invalid.

#### Email

**VERIFIED:** `email_tasks.status` and dispatch intents model approval, cancellation, claims, retries, and provider outcomes. Dispatch intents include `created`, `submitted`, `uncertain`, and `held` active states in the schema/indexes. Recovery and reconciliation RPCs exist in `0010`.

- Unclaimed pending/approved work: **CANCEL** through the existing task lifecycle where safe.
- Claimed or processing work: active; require lease fencing and worker cooperation.
- Submitted/uncertain intents: **RECONCILE**; a provider response is required before deletion completion.
- Sent delivery: cannot be recalled; retain only the minimum sanitized evidence approved by policy.

#### Google Sheets integration

**VERIFIED:** `integration_sync_tasks` uses `request_state` (`pending`, `approved`, `rejected`), `operational_status` (`queued`, `processing`, `retry_wait`, `failed`, `synced`), `active_sync`, `reconciliation_required`, lease fields, and current attempt outcome including `uncertain`. Attempts and reconciliations preserve provider evidence and `unresolved` outcomes.

- Pending/rejected: can be cancelled/left non-operational if no provider operation exists.
- Queued/retry-wait: must be stopped before deletion.
- Processing/active: active work; fence and reconcile.
- Failed with `reconciliation_required`, uncertain attempts, or unresolved reconciliation: must block completion.
- Synced/confirmed: external data may remain; repository has no delete/redaction operation.

**VERIFIED:** the approved payload contains candidate name, email, assessment data, date, and application ID (`0009` payload validator and approval RPC). **UNVERIFIED:** Google Sheets row deletion or redaction, row identity guarantees, and provider outcome semantics.

#### CV Storage

**VERIFIED:** no bucket configuration or Storage client call is in repository source or migrations. **UNVERIFIED:** all actual bucket/path/policy behavior.

Storage deletion must be a separate, server-only stage. A database-row deletion or a returned path is not evidence that an object was removed. Missing-object behavior, timeout, partial deletion, and retry semantics must be verified before execution is enabled.

### D2. Required future executor safeguards

**D-001 — Use a staged, fenced, server-only executor.** The executor must:

1. Claim one approved request under a database lock and unique execution key.
2. Mark the application as deletion-in-progress in a way that blocks new application work without making the final tombstone visible as active.
3. Prevent new processing/email/integration claims and reject stale claim tokens.
4. Cancel safe queued work and record each cancellation stage.
5. Reconcile active leases and uncertain provider outcomes; never infer completion from timeout.
6. Enumerate trusted CV paths and verify path ownership before Storage removal.
7. Record stage-level outcomes, bounded error codes, retry counts, and uncertainty without storing CV text, signed URLs, credentials, or provider payloads.
8. Retry idempotently with a durable lease and recover an executor crash after any stage.
9. Finalise the database tombstone only after all required stages have confirmed outcomes.
10. Treat partial/unknown Storage or provider outcomes as blocked/failed and recoverable, never completed.

No long-running implementation should be assumed to fit Vercel Free or n8n trial infrastructure. A short, resumable executor can be designed, but its deployment and timeout behavior require production verification.

### D3. Recovery scenarios

| Failure | Required result |
|---|---|
| Crash before claim | Request remains approved and claimable. |
| Crash after database claim, before external work | Lease expiry creates a recoverable blocked/failed attempt; no ordinary cancellation. |
| Storage timeout/unknown result | Block; reconcile object state before retry/finalisation. |
| Some Storage objects removed, others fail | Record per-stage/attempt result; retry idempotently; do not delete database metadata or claim completion until policy says the remaining outcome is resolved. |
| Email submitted then worker crashes | Reconcile provider delivery by idempotency/provider reference; do not send a duplicate or claim cancellation. |
| Sheets request submitted then worker crashes | Reconcile by provider operation/row identity; unresolved remains blocked. |
| Stale processing worker completes after approval | Database completion RPC rejects invalid claim token/deletion generation and must not write to a deleted application. |
| Duplicate executor invocation | Lock/request execution key returns the existing attempt or completed result without repeating destructive work. |

## Production verification checklist

Before Phase 2 execution design is approved, obtain evidence for:

- Actual Supabase Storage bucket name, privacy setting, policies, object path convention, signed URL routes, upload/download implementation, service-role delete permission, list/remove behavior, and already-missing-object semantics.
- Deployed processing, email, and integration worker runtimes, claim-token handling, lease recovery, cancellation behavior, and provider idempotency.
- n8n workflow definitions, credential scope, network path, and confirmation that no service-role key is exposed to browser/n8n unnecessarily.
- Google Sheets row identity, delete/redact API support, provider references, timeout semantics, and reconciliation procedure.
- Email provider message lookup/uncertain-delivery behavior and inability/ability to recall sent messages.
- External exports, backups, analytics, notifications, logs, and retention obligations outside this repository.
- Legal/compliance basis for retaining consent, decision, history, delivery, and integration evidence; no retention period is prescribed by this document.
- Production data preflight for duplicate candidate/job applications and any previously applied deletion columns/tables.

## Decision register

| ID | Problem | Decision | Evidence | Risks/trade-offs | Dependencies / verification |
|---|---|---|---|---|---|
| A-001 | Deleted tombstones block legitimate reapplication under the current global unique constraint. | Replace global `(candidate_id, job_id)` uniqueness with active-only uniqueness, backed by an explicit deletion lifecycle marker; preserve tombstone UUID/reference. | `0004` constraint and `create_application`; current routes/RPCs; Phase 1 matrix. | Migration and query complexity; multiple deleted histories require explicit reporting filters; accidental resurrection must be prevented. | Data preflight, migration review, `create_application` compatibility tests, production status of `0018`. |
| B-001 | Immutable consent evidence may contain personal data but supports legal/compliance proof. | Do not disable immutability. Retain only the minimum justified evidence; any minimisation requires a controlled, audited mechanism or separate projection. | `0005` consent trigger and restrictive FKs. | Retention may preserve personal data; anonymisation may destroy legal proof. | Legal/compliance decision and field-level evidence model. |
| B-002 | Immutable decision/history/audit records contain application/person references and free text. | Preserve justified audit evidence, minimise ordinary visibility, and avoid in-place rewrite/delete. New deletion audit must be append-only and allow-listed. | `0006`, `0007`, `0009`, `0010` triggers/guards and FKs. | Existing records may remain identifiable; broad redaction could invalidate audit semantics. | Retention policy, narrowly scoped DB operation design, audit tests. |
| C-001 | AI assessment JSON can retain CV-derived personal data after CV deletion. | Separate provenance/minimal decision evidence from candidate-derived content; delete/redact raw output and narrative content unless justified. Do not bypass assessment protections. | `0006` assessment fields/guards; `0012`/`0015` reads; `0009` integration source. | Derived content may be needed for legitimate review; deleting it may reduce explainability. | Legal/product decision, assessment dependency preflight, safe minimisation mechanism. |
| D-001 | Database and external operations are not atomic; workers/providers can be active or uncertain. | Use a staged, fenced, server-only executor with durable attempts, idempotent retries, reconciliation, lease recovery, and completion only after confirmed required outcomes. | `0008`, `0009`, `0010` state/lease/reconciliation RPCs; absence of worker/Storage source. | Operational complexity; free-tier timeouts; external deletion may be unsupported. | Worker/Storage/provider verification, deployment design, recovery testing. |

## What is settled

- Candidate profiles are preserved; candidate-wide deletion is out of scope.
- The current global candidate/job uniqueness rule cannot remain unchanged if approved reapplication is required.
- Active-only uniqueness with a separate deletion lifecycle marker is the recommended architecture.
- Existing immutability protections must not be disabled casually or bypassed.
- New deletion audit evidence must be minimal, append-only, bounded, and free of CV contents/secrets.
- Assessment raw/narrative output is candidate-derived until proven otherwise and cannot be retained automatically merely because it is AI-generated.
- Active/uncertain processing, email, integration, and Storage operations block final deletion until safely cancelled or reconciled.
- No external deletion capability or worker runtime is verified by this repository.

## What remains unresolved

- Legal/compliance retention treatment for consent, assessments, overrides, histories, delivery evidence, and integration evidence.
- Whether candidate linkage may remain on the tombstone and for how long.
- Exact field-level anonymisation mechanism compatible with immutable records and restrictive FKs.
- Actual Storage and provider capabilities.
- Deployed worker/n8n runtime, credentials, leases, cancellation, and recovery behavior.
- Whether external Sheets/email records can be deleted, redacted, or only reconciled.
- Production data state and whether any draft `0018` objects have been applied elsewhere.

## What must not be implemented yet

- Do not apply or replace `0018`.
- Do not change the `(candidate_id, job_id)` constraint or add the partial index before data preflight and migration review.
- Do not delete CV rows, assessment rows, immutable history, consent, email, or integration records.
- Do not add Storage deletion code or a destructive worker before actual capabilities and recovery behavior are verified.
- Do not expose deletion audit details through ordinary recruiter routes.
- Do not treat a database deletion or Storage API request as proof of external deletion without verified evidence.

## Required completion before Phase 2

1. Obtain legal/compliance decisions for each retained immutable record and assessment field group.
2. Verify production/deployed Storage, worker, email, Sheets, n8n, export, and backup capabilities.
3. Run a duplicate candidate/job data preflight and confirm the state of all environments.
4. Design the active-only uniqueness migration and update `create_application` contract tests.
5. Design a controlled, append-only-compatible handling path for immutable records, or formally approve retaining them in restricted audit storage.
6. Define the assessment minimisation contract and dependency order.
7. Define the executor state machine, fencing/lease model, stage ledger, recovery operations, and provider reconciliation proof.
8. Review and approve the future database architecture before any SQL or application implementation begins.
