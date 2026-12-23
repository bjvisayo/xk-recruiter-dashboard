# Application Deletion — Phase 1 Dependency and Retention Matrix

## 1. Purpose and scope

This document is the Phase 1 evidence base for application-only deletion. It records repository-verified fields, foreign-key dependencies, immutability controls, current access paths, and a recommended treatment for each application-related data category.

The candidate profile is explicitly outside the deletion scope and must remain intact, including when the application being deleted is the candidate's only application. This document does not implement deletion, alter a schema, apply a migration, change source code, or make a legal retention determination.

The untracked `supabase/migrations/0018_application_deletion_workflow.sql` is inspected as an unapproved draft only. It is not treated as an applied migration or an accepted implementation.

### Evidence labels

- **VERIFIED** — directly supported by repository contents.
- **INFERRED** — a technical conclusion derived from verified schema/code behavior.
- **UNVERIFIED** — requires deployment, Supabase, provider, worker, or legal evidence not present in the repository.
- **RECOMMENDATION** — proposed treatment for design review, not current functionality.

### Retention categories

`PRESERVE`, `DELETE`, `ANONYMISE`, `REDACT`, `CANCEL`, `RECONCILE`, `RETAIN_MINIMAL_AUDIT`, and `VERIFY_BEFORE_DECISION` are design labels. They do not describe existing behavior.

## 2. Repository inspection methodology

The review inspected:

- Git status, complete working-tree diff, and protected migration status before inspection.
- Migrations `0004` through `0018`, including table definitions, foreign keys, checks, indexes, grants, RPCs, and triggers.
- Authentication, application queries/actions/assignment, dashboard application routes/components, integration server code, types, and package dependencies.
- All repository references to Storage, buckets, signed URLs, CV upload/replacement, n8n, Google Sheets, email delivery, and processing workers.
- Existing tests and architecture/TRD documents, using them only as documentation evidence where implementation was absent.

Initial Git state was:

```text
 M src/server/applications/actions.ts
?? docs/application-deletion-technical-design-review.md
?? supabase/migrations/0018_application_deletion_workflow.sql
```

The requested target document was absent before this task. The three listed artifacts were left untouched.

## 3. Current implementation findings

### Verified implementation

- `candidates` and `applications` are separate tables. `applications.candidate_id` is a restrictive foreign key to `candidates`.
- Current dashboard list/detail access is through `list_dashboard_applications` and `read_dashboard_application`, called by `src/server/applications/queries.ts`.
- Current application routes are `src/app/dashboard/applications/page.tsx` and `src/app/dashboard/applications/[applicationId]/page.tsx`.
- Current status and assignment mutations call `change_application_status` and `assign_application` from `src/server/applications/actions.ts` and `src/server/applications/assignment.ts`.
- Assessment creation, persistence, transitions, and override creation are database RPCs in `0006`, `0013`, and `0016`; the server action calls the privileged server client.
- `processing_jobs`, integration sync tasks, and email tasks have durable state, claims, leases, retries, or reconciliation fields in migrations `0008`–`0010`.
- Authentication uses `requireActiveProfile()` in `src/lib/auth/server.ts`. Privileged RPC calls use the server-only service-role client in `src/lib/supabase/privileged-server.ts`.
- No tracked source file calls `supabase.storage.from`, creates a Storage bucket, uploads a CV, generates a signed URL, or removes a Storage object.
- No tracked worker implementation is present for processing, email, or integration task claims. The repository contains database worker RPCs and integration approval code, but not the deployed worker runtime.
- There is no tracked deletion UI, admin deletion-history route, or deletion-aware dashboard query.

### Unapproved draft evidence

The untracked `0018_application_deletion_workflow.sql` proposes deletion request, audit, attempt, tombstone, and execution RPCs. It is incomplete for Phase 1 purposes and must not be applied without redesign. In particular, it does not establish a complete treatment for assessments, history, consent, email dispatch evidence, integration snapshots, append-only audit enforcement, failed-execution recovery, or verified Storage deletion.

## 4. Field-level retention matrix

### 4.1 Shared identity, agency, job, and application anchor

| Table / relevant columns | Information and identity | FK / immutability / access evidence | Recommended treatment | Category, risks, and evidence |
|---|---|---|---|---|
| `public.candidates`: `id`, `first_name`, `last_name`, `email`, generated `normalized_email`, `phone`, `location`, `linkedin_url`, `portfolio_url`, `professional_summary`, `is_archived`, `merged_into_candidate_id`, timestamps | Candidate identity and contact/profile information. Directly identifies the candidate; not application-specific. | `applications.candidate_id → candidates.id ON DELETE RESTRICT`; self-merge FK is also `RESTRICT`. No candidate deletion operation is in scope. | **PRESERVE** intact. Do not clear or delete because an application is deleted. | Candidate-only data. The only-application case must preserve this row. Evidence: `0004_candidates_and_applications.sql`, `candidates_merged_into_fkey`. |
| `public.applications`: `id`, `application_ref`, `candidate_id`, `job_id`, `applied_job_version_id` | Stable application identity, candidate linkage, job linkage, and immutable applied-job context. `id` is referenced by many child tables. | Primary key; unique `application_ref`; unique `(candidate_id, job_id)`; restrictive FKs to candidate, job, job version. | **PRESERVE** row as an anonymised tombstone. Retain UUID and only fields needed for referential integrity/audit. Keep `candidate_id` only if required for integrity or approved audit, with a documented privacy decision. | Application anchor. Candidate linkage may itself be identifying, so linkage minimisation requires legal/compliance review; removing it would require redesigning many FKs and would weaken evidence. Evidence: `0004`, `0005`–`0010`, `0018` draft. |
| `public.applications`: `assigned_recruiter_id`, `created_by` | Staff attribution, not candidate data, but associated with the application. | Restrictive FKs to `profiles`; assignment history separately retains staff IDs. | **ANONYMISE** or clear on the tombstone if staff attribution is not required; **RETAIN_MINIMAL_AUDIT** only where an approved audit need exists. | Must not delete profiles. Existing assignment/status RPCs must reject deleted applications. Evidence: `0004`; `0007` assignment/status functions; `src/server/applications/assignment.ts`. |
| `public.applications`: `source`, `source_details` | Application origin; `source_details` may contain free text or personal data. | `source` check allows `website`, `linkedin`, `email`, `manual_entry`, `other`; no field-level redaction trigger. | **REDACT** `source_details`; preserve a non-sensitive source category only if useful for aggregate audit. | Free-text risk. Evidence: `0004` application checks; `0018` draft clears `source_details` and changes source to `other`, but this is not approved behavior. |
| `public.applications`: `status`, `is_archived`, `withdrawal_reason`, `withdrawn_at`, `created_at`, `updated_at` | Recruitment stage, archival flag, withdrawal explanation, and timestamps. `withdrawal_reason` may contain personal/free text. | Status check has no deleted value. Withdrawal consistency requires `withdrawn_at` only for `withdrawn`; `set_updated_at` trigger applies where defined. | Add a separate deletion marker rather than inventing a current status value; **ANONYMISE/REDACT** withdrawal reason and operational fields as policy permits; preserve minimal timestamps. | Do not alter existing status definitions during Phase 1. Existing status history references the application. Evidence: `0004`, `0007`, `0012`, `0015`, `src/lib/applications/types.ts`. |
| `public.profiles`: `id`, `full_name`, `email`, `role`, `is_active`, timestamps | Staff identity and authorisation data. | `profiles.id → auth.users.id ON DELETE RESTRICT`; many application/audit FKs are `RESTRICT`. | **PRESERVE**. Never delete or anonymise staff merely to remove application attribution. | Deactivation is the existing lifecycle; deletion design must keep historical attribution safe. Evidence: `0002`, `0011`, `src/lib/auth/server.ts`. |
| `public.jobs`, `public.job_versions`, `public.job_criteria`, `public.job_questions` | Shared job definitions and the immutable job version/question context. Job descriptions can contain business information, not candidate application data. | Application/job and applied-version FKs are `RESTRICT`; answers reference job questions. Published job versions are guarded against mutation/deletion. | **PRESERVE** untouched. | Deleting an application must not alter job evidence or question definitions. Evidence: `0003`, `0004`, `0005`, `guard_published_job_version`, `guard_published_job_child`. |
| `public.agency_settings` | Single-deployment agency branding/configuration, including CV size/provider defaults. | Singleton unique key; integration/email references use agency settings. | **PRESERVE** untouched. | No application-only deletion basis. Evidence: `0002`, `0009`, `0010`. |

### 4.2 CV, answers, and consent

| Table / relevant columns | Information and identity | FK / immutability / access evidence | Recommended treatment | Category, risks, and evidence |
|---|---|---|---|---|
| `public.cv_versions`: `id`, `application_id`, `version_number`, `storage_path` | CV version identity and private object locator; `storage_path` is a direct external data reference. | `application_id → applications.id ON DELETE RESTRICT`; unique `(application_id, version_number)`; composite key referenced by assessments and processing jobs. No Storage SQL object/policy exists in repo. | Storage object: **VERIFY_BEFORE_DECISION**, then **DELETE** only after confirmed idempotent removal. Database row: **VERIFY_BEFORE_DECISION**; delete or **ANONYMISE** only after assessment/processing dependencies are handled. Never delete metadata blindly. | Object deletion and row deletion are separate operations. Evidence: `0005`; `0006` `cv_versions_id_application_id_key`; `0008` composite FK; Storage search has no implementation. |
| `cv_versions`: `original_filename`, `mime_type`, `file_size_bytes`, `sha256_hash`, `is_current`, `created_at`, `uploaded_by` | File metadata, potentially identifying filename, hash and uploader attribution. | `uploaded_by → profiles.id ON DELETE SET NULL`; current-version partial unique index. | **DELETE** unnecessary metadata with the CV row, or **ANONYMISE** minimal audit fields if required. Do not retain filename/path in deletion audit. | Hash may be personal-data-adjacent and can support correlation. Evidence: `0005`, `cv_versions_one_current_idx`. |
| `cv_versions`: `extraction_status`, `extracted_text`, `extraction_error` | Processing state, extracted CV content, and potentially sensitive failure text. | Extraction states checked; processing jobs reference CV; no payload sanitisation guarantee. | `extracted_text`: **DELETE**. `extraction_error`: **REDACT** or delete sensitive content. State: **RETAIN_MINIMAL_AUDIT** only if needed after all jobs are terminal. | Extracted text is application personal data even if the original object is gone. Evidence: `0005`, `0008`. |
| `public.application_answers`: `id`, `application_id`, `job_question_id`, `answer_text`, `answer_json`, `created_at` | Candidate answers and structured application responses; may directly identify or describe the candidate. | Application FK and question FK are `RESTRICT`; unique `(application_id, job_question_id)`; value check. | **DELETE** unnecessary answers, or **ANONYMISE** only if a justified aggregate/audit need exists. | Deleting requires explicit ordering and must not delete job questions. Evidence: `0005`, `validate_application_answer_job_version`, `record_application_answer`. |
| `public.consent_records`: `id`, `candidate_id`, `application_id`, `consent_type`, `basis`, `policy_version`, `confirmed_by_candidate`, `declared_by_profile_id`, `captured_at`, `capture_method` | Consent/legal-basis evidence, candidate and application linkage, actor and policy version. | Candidate/application FKs are `RESTRICT`; declarer FK is `SET NULL`; `guard_consent_record_immutability` prevents changes. | **VERIFY_BEFORE_DECISION** with legal/compliance owner; then **RETAIN_MINIMAL_AUDIT** or **ANONYMISE** only where legally justified. Do not casually delete or mutate. | The repository cannot establish the necessary retention basis. Removing the application FK would require a new evidence model. Evidence: `0005` `validate_consent_application_candidate`, `guard_consent_record_immutability`, `record_consent`. |

### 4.3 Assessments and overrides

| Table / relevant columns | Information and identity | FK / immutability / access evidence | Recommended treatment | Category, risks, and evidence |
|---|---|---|---|---|
| `public.assessments`: `id`, `application_id`, `cv_version_id`, `job_version_id`, `assessment_number`, `status`, `provider`, `model_name`, prompt/output versions, thresholds, timestamps | Assessment identity, application/CV/job references, operational state and model provenance. | Application FK `RESTRICT`; composite CV/application and application/job-version FKs `RESTRICT`; unique application/number; `assessments_prevent_delete`; guarded updates. | **RETAIN_MINIMAL_AUDIT** for provenance only if justified; otherwise **ANONYMISE** references/content after dependency review. Do not delete CV rows while assessment FKs remain. | Assessment row can remain linked to the tombstone but ordinary reads must exclude it. Evidence: `0006` table and `assessments_guard_update`, `assessments_prevent_delete`, `transition_assessment`. |
| `assessments`: `provider_overall_score`, `calculated_overall_score`, recommendations, evidence coverage, `requires_human_review`, disagreement fields | Recruitment decisions and model-derived candidate evaluation. | Included in dashboard read RPCs; integration approval source consumes scores/recommendations. | **VERIFY_BEFORE_DECISION**; likely **ANONYMISE** or retain only a minimal non-personal outcome, subject to legal/business policy. | Scores can still be personal data when linked to an application ID. Evidence: `0012`, `0015`, `0009` `read_integration_sync_approval_source`. |
| `assessments`: `criterion_results`, `strengths`, `gaps`, `missing_information`, `screening_questions`, `raw_output`, `error_code`, `error_summary` | CV-derived text, provider output, explanations, and failure details; potentially contains full candidate data. | JSON fields have schema/status checks but no deletion/anonymisation routine; integration payload validation prohibits some sensitive keys only for approved Sheets payloads. | `raw_output` and CV-derived JSON: **DELETE** or **REDACT**. Error text: **REDACT**. Retain only bounded, anonymised operational evidence if required. | Highest data-retention risk. Evidence: `0006`; `0009` `integration_sync_validate_payload`; `src/server/integration-sync/source-adapter.ts`. |
| `public.assessment_overrides`: `id`, `assessment_id`, `application_id`, `decision`, `reason`, `decided_by`, `created_at`, `idempotency_key` | Human decision, free-text rationale, actor identity, application/assessment linkage and replay key. | Composite assessment/application FK `RESTRICT`; decided-by FK `RESTRICT`; immutability trigger; unique idempotency key in `0016`; legacy RPC removed in `0017`. | **RETAIN_MINIMAL_AUDIT** for the decision and actor where justified; **REDACT/ANONYMISE** free-text reason and application-derived content only through a reviewed append-only-compatible design. | Do not bypass `assessment_overrides_prevent_change` or delete rows casually. Evidence: `0006`, `0013`, `0016`, `0017`. |

### 4.4 History, activity, and audit

| Table / relevant columns | Information and identity | FK / immutability / access evidence | Recommended treatment | Category, risks, and evidence |
|---|---|---|---|---|
| `application_status_history`: `id`, `application_id`, previous/new status, `changed_by`, `change_reason`, `created_at` | Immutable status timeline; reason may include candidate or recruiter free text; actor identifies staff. | Application and actor FKs `RESTRICT`; initial-row unique index; history/audit validation and change functions; `history_audit_prevent_change`. | **RETAIN_MINIMAL_AUDIT** for lifecycle evidence; **REDACT/ANONYMISE** free text and unnecessary identity only if policy permits without destroying evidence. | Existing history should not be deleted merely to hide the tombstone. Ordinary reads must not expose it after deletion. Evidence: `0007` `change_application_status`, `history_audit_prevent_change`. |
| `assignment_history`: `id`, `application_id`, previous/new recruiter IDs, `changed_by`, `reason`, `created_at` | Assignment audit and staff identities; free-text reason. | All application/profile FKs `RESTRICT`; history protection; `0015` read RPC projects staff identity objects. | **RETAIN_MINIMAL_AUDIT** if required; **REDACT** reason and minimise staff identity in deletion-facing views. | Retaining all recruiter names may be unnecessary personal/staff exposure. Evidence: `0007`, `0015` `read_dashboard_application`. |
| `activity_logs`: `id`, actor fields, `action`, `entity_type`, `entity_id`, `summary`, `metadata`, `created_at` | General audit activity; summary/metadata may contain candidate data, application IDs, integration details, or free text. | Actor shape and metadata-object checks; action allow-list; `history_audit_insert_activity`; history audit change protection. | **RETAIN_MINIMAL_AUDIT** for deletion/security events; **REDACT** application data from metadata and summary. Extend action support only through a future migration. | Existing action list has application and integration actions but no deletion actions in the protected migrations. Evidence: `0007`, `0009` action check and audit helpers. |
| `application_deletion_requests`, `application_deletion_audit`, `application_deletion_attempts` in untracked `0018` | Proposed request reason, actors, states, blocker/error summaries, removed categories, execution evidence. | Draft uses restrictive FKs and revoked grants, but has no append-only trigger for these new audit tables; rejected actor has no dedicated column. | **VERIFY_BEFORE_DECISION**; then **RETAIN_MINIMAL_AUDIT** with strict allow-lists and append-only enforcement. Never store CV text, signed URLs, credentials, candidate fields, or provider payloads. | Unapproved draft only. Evidence: untracked `0018_application_deletion_workflow.sql`. |

### 4.5 Processing jobs

| Table / relevant columns | Information and identity | FK / immutability / access evidence | Recommended treatment | Category, risks, and evidence |
|---|---|---|---|---|
| `processing_jobs`: `id`, `job_type`, `application_id`, `cv_version_id`, `assessment_id`, `idempotency_key` | Durable extraction/assessment work identity and parent references. | Application, CV/application, and assessment/application FKs are `RESTRICT`; job shape check; idempotency unique index. | **CANCEL** queued/retry-wait jobs; **RECONCILE** processing jobs with active leases/provider calls; do not delete until child dependency policy is resolved. | New claims/enqueues must be rejected once deletion state is active or executing. Evidence: `0008` `enqueue_processing_job`, `claim_processing_jobs`. |
| `processing_jobs`: `status`, priority, attempts, availability, lease fields, worker ID, completion timestamp | Operational queue/worker state. | Status, lease, completed-at checks; recovery functions `processing_jobs_recover_one` and `recover_expired_processing_jobs`. | **CANCEL** or transition through existing safe worker/recovery semantics; **RETAIN_MINIMAL_AUDIT** for sanitized outcome. | An active lease cannot be assumed stopped merely because deletion was approved. Evidence: `0008` worker/recovery RPCs. |
| `processing_jobs`: `last_error_code`, `last_error_summary` | Failure diagnosis; summary may contain extracted CV or provider output if workers wrote unsafe text. | Length checks only; no content sanitisation. | **REDACT** sensitive error text; preserve bounded codes only. | Requires inspection of deployed worker behavior, which is absent. Evidence: `0008`; worker runtime **UNVERIFIED**. |

### 4.6 Integration synchronisation

| Table / relevant columns | Information and identity | FK / immutability / access evidence | Recommended treatment | Category, risks, and evidence |
|---|---|---|---|---|
| `integration_destinations`: provider, integration key, account/spreadsheet/sheet identifiers, mappings, write range/mode, agency and creator IDs | External destination configuration, including provider account and spreadsheet references. Not normally candidate-specific, but can identify the external destination. | Agency/creator FKs `RESTRICT`; destination reference guards and admin-only management functions. | **PRESERVE**. Do not alter shared destination configuration for one application. | External deletion capability must be checked against this configuration, not assumed. Evidence: `0009` `integration_destinations`, `create_integration_destination`, `update_integration_destination`. |
| `integration_sync_tasks`: `application_id`, request/approval state, operational status, `active_sync`, `reconciliation_required`, idempotency keys | Sync operation identity and lifecycle. | Application/destination/requester/approver/rejector/assessment/override FKs `RESTRICT`; approved snapshot guard; lease and terminal-state checks. | Pending: **CANCEL** if safe. Processing/active/failed/uncertain: **RECONCILE**. Do not complete deletion while unresolved. | Approved operations can contain candidate name/email and application ID. Evidence: `0009` task checks, `claim_integration_sync_tasks`, `prepare/start/complete/reconcile` RPCs. |
| `integration_sync_tasks`: `approved_payload`, hashes/JCS, `approved_destination_snapshot`, approved assessment/override IDs | Snapshot of data approved for Google Sheets, including name, email, scores, strengths/gaps, recommendation, date and application ID. | Payload allow-list rejects CV/raw output/credentials/tokens; approved snapshots are immutable. | **REDACT** or **ANONYMISE** unnecessary personal payload/snapshot fields only through an append-only-compatible policy; preserve hashes/references only if justified. | Approved payload is definitely personal data by repository validation. Evidence: `0009` `integration_sync_validate_payload`, `approve_integration_sync`. |
| `integration_sync_attempts`: provider outcome, attempt/reference/row locator, error fields, timestamps | Provider operation evidence; row locator and provider reference can identify external data. | FK to task `RESTRICT`; outcome check includes `uncertain`; immutable history guard. | **RECONCILE** uncertain/active attempts; **RETAIN_MINIMAL_AUDIT** sanitized provider outcome; **REDACT** error text and row locator where unnecessary. | No deletion operation or provider guarantee is present. Evidence: `0009` attempts and `integration_sync_prevent_history_change`. |
| `integration_sync_reconciliations`: evidence IDs, spreadsheet/sheet IDs, hashes, matched/duplicate counts, outcome/evidence summary, admin ID | Reconciliation evidence for external state; can reveal destination and operation identity. | FKs to task/attempt/destination/admin `RESTRICT`; outcomes include `unresolved`; idempotency unique index; history protected. | **RECONCILE** unresolved outcomes before completion; **RETAIN_MINIMAL_AUDIT** sanitized evidence. | `unresolved` must block deletion. Google Sheets row deletion/redaction is **UNVERIFIED**. Evidence: `0009` reconciliation table and `reconcile_integration_sync`. |

### 4.7 Email operations

| Table / relevant columns | Information and identity | FK / immutability / access evidence | Recommended treatment | Category, risks, and evidence |
|---|---|---|---|---|
| `email_tasks`: `id`, `agency_id`, nullable `application_id`, idempotency, recipient, template/version, subject, `rendered_payload` | Candidate/application notification content, recipient address, subject, rendered body/payload. | Application and agency FKs `RESTRICT`; status, approval, cancellation, lease, payload checks; task creation/approval/cancel/claim RPCs. | Pending/claimable: **CANCEL**. Database content after terminal delivery: **REDACT** unnecessary recipient, subject, and payload. | Sent email cannot be recalled externally. Claimed tasks require worker coordination. Evidence: `0010` `create_email_task`, `approve_email_task`, `cancel_email_task`, `claim_email_tasks`. |
| `email_tasks`: status, failure class, approval/cancellation actor/time, provider, provider message ID, attempts, leases, errors | Delivery state, staff attribution, provider evidence, worker state and failures. | Lease/terminal/cancellation checks; retry/recovery RPCs. | **RECONCILE** submitted/uncertain deliveries; **RETAIN_MINIMAL_AUDIT** provider outcome; **REDACT** error text. | Existing schema has no deletion-state guard. Evidence: `0010` `recover_expired_email_dispatch_intents`, `reconcile_email_dispatch_intent`. |
| `email_dispatch_intents`: task ID, attempt/email idempotency keys, status, claim token, provider message ID, timestamps, error, reconciliation metadata | Exact dispatch-attempt and provider-outcome evidence; metadata may contain sensitive provider details. | FK to email task `RESTRICT`; unique active-task and idempotency indexes; parent/identity guards prevent reassignment/deletion and protect history. | **RECONCILE** `created`, `submitted`, `uncertain`, or `held`; **RETAIN_MINIMAL_AUDIT** sanitized terminal evidence; **REDACT** metadata not needed for proof. | Claim token/credentials must never enter deletion audit. Evidence: `0010` `email_dispatch_intents_validate_parent`, `email_dispatch_intents_guard_identity`, `record_email_dispatch_outcome`. |

## 5. Foreign-key and dependency analysis

The application row is referenced by at least these restrictive relationships:

```text
applications
├── candidates (parent, candidate must be preserved)
├── cv_versions
│   ├── assessments (also references CV/application pair)
│   └── processing_jobs (also references CV/application pair)
├── application_answers
├── consent_records
├── assessments
│   └── assessment_overrides
├── application_status_history
├── assignment_history
├── activity_logs (logical entity reference; no FK)
├── processing_jobs
├── integration_sync_tasks
│   ├── integration_sync_attempts
│   └── integration_sync_reconciliations
├── email_tasks
│   └── email_dispatch_intents
└── application_deletion_* (only in untracked 0018 draft)
```

Additional application-linked FKs include profile actors, job/job-version context, assessments, overrides, agency settings, destinations, and job questions. All observed child application FKs use `ON DELETE RESTRICT`; no application cascade is available or desirable.

### Dependency conclusions

1. **VERIFIED:** deleting `applications` first is impossible under the current restrictive graph and would destroy the tombstone requirement anyway.
2. **INFERRED:** finalisation must retain the application row, explicitly handle application-owned children, and either retain or anonymise FK-referenced evidence rather than deleting it blindly.
3. **VERIFIED:** deleting a Storage object does not delete `cv_versions`; the repository has no Storage operation at all.
4. **VERIFIED:** deleting `cv_versions` can fail while assessments or processing jobs reference it through composite restrictive FKs.
5. **INFERRED:** processing/integration/email work must be stopped or reconciled before deleting application-derived rows because external operations are not transactionally coupled to Postgres.
6. **UNVERIFIED:** whether a candidate/application linkage may be anonymised while still satisfying legal evidence and dashboard requirements.

## 6. Application tombstone design considerations

### Columns that must remain or be considered

- `id`: must remain as the stable tombstone identity because audit, request, task, history, and external evidence can reference it.
- `candidate_id`: technically can remain under the current schema, but retains a candidate linkage. Removing it would require redesigning restrictive child references and could undermine evidence. **VERIFY_BEFORE_DECISION** with legal/compliance and dependency owners.
- `job_id` and `applied_job_version_id`: useful for referential integrity and historical context, but they can reveal the job association. Retain only if required by audit/legal/business evidence; otherwise a new anonymised evidence model is safer than breaking FKs.
- `application_ref`: current unique reference can be replaced with a non-sensitive tombstone reference only through a controlled migration/finalizer. The repository does not define a deleted reference convention.
- `assigned_recruiter_id`, `created_by`: can be cleared if staff attribution is not required; never delete the referenced profile.
- `source_details`, `withdrawal_reason`: free text should be redacted; source category and minimal timestamps may remain.
- `status`: existing status check does not include `deleted`; inventing a new normal status would require changing all status types and history checks. A separate deletion marker is technically lower-risk, but all readers/writers must enforce it.
- `is_archived`: not equivalent to deletion and must not be used as the deletion state.

### Viable options

| Option | Advantages | Trade-offs |
|---|---|---|
| Separate `deletion_state` plus existing status | Avoids changing the established recruitment status enum/checks; supports explicit tombstone semantics. | Every list/detail/write/RPC path must check it; status remains misleading unless hidden from all normal views. |
| Add `deleted` to the existing application status | One visible state field. | Requires changing status checks, types, history checks, filters, metrics, and all status workflows; risks mixing operational status and privacy lifecycle. |
| Move retained evidence to a separate tombstone table and anonymise/null application links | Stronger data minimisation. | Conflicts with restrictive child FKs, existing audit designs, and current RPC shapes; requires a broad dependency migration and legal approval. |

**RECOMMENDATION:** use a separate deletion lifecycle marker while retaining the application UUID, but do not decide the final set of retained foreign-key columns until the field-level retention/legal review is approved. Do not add or change status values during Phase 1.

## 7. CV Storage and external integration findings

### CV Storage

**VERIFIED:** no source, migration, configuration, or package reference establishes a bucket, `storage.from`, upload, signed URL, path generation, or object deletion operation. The architecture/TRD documents describe private Storage, but documentation is not runtime evidence.

**UNVERIFIED production requirements:** bucket name and privacy setting; object path ownership; upload route; signed URL route; Storage policies; server-role delete permission; object listing; behavior when an object is already absent; timeout/idempotency semantics; and whether the current deployment uses the documented path convention.

**RECOMMENDATION:** do not mark deletion complete based on deleting a `cv_versions` row or on a presumed Storage API call. First verify the actual bucket and implement a server-only adapter that validates application ownership of every path, removes objects idempotently, records bounded outcomes, and treats unknown outcomes as blocked.

### Google Sheets and n8n

**VERIFIED:** `0009` stores an approved payload containing candidate name/email, assessment signals, date, and application ID. It records destination snapshots, attempts, provider references, row locators, and reconciliation evidence. Existing code in `src/server/integration-sync/approval-server.ts` and `source-adapter.ts` supports approval-source validation, not deletion.

**VERIFIED:** no repository function performs Google Sheets row deletion or redaction. The database supports reconciliation outcomes including `unresolved`, but that is evidence storage, not provider deletion.

**UNVERIFIED:** n8n workflow deployment, credentials, worker runtime, Google Sheets delete capability, row identity guarantees, and whether a provider timeout can be resolved safely.

**RECOMMENDATION:** active, queued, failed-with-reconciliation, or uncertain tasks block deletion until reconciled. Do not claim external erasure without provider-supported and verifiable evidence.

## 8. Processing and execution-blocking dependencies

| Operation | Repository evidence | Phase 1 conclusion |
|---|---|---|
| CV extraction | `processing_jobs.job_type = extract_cv`, CV/application composite FK, extraction states in `cv_versions` | **CANCEL** queued/retry work; **RECONCILE** active lease/provider call; extracted text must be **DELETE/REDACT**. |
| AI assessment | `assess_application` jobs, assessment status/lease/result fields | **RECONCILE** submitted or active work; raw outputs and CV-derived fields require **DELETE/REDACT** review. |
| Processing recovery | `processing_jobs_recover_one`, `recover_expired_processing_jobs` | Existing recovery can recover leases, but deletion-specific guards and state transitions are absent. |
| Email creation/claim | `create_email_task`, `claim_email_tasks`, lease/status checks | Pending work must be **CANCEL**led; claimed/submitted work requires worker coordination and **RECONCILE**ment. |
| Email uncertain outcome | dispatch intent statuses include `uncertain` and reconciliation RPCs | Must block completion until reconciled; sent messages cannot be recalled. |
| Integration sync | task operational states include queued/processing/retry_wait/failed/synced; `reconciliation_required` and uncertain attempt outcomes exist | Active or unresolved work must **RECONCILE**; no external delete capability is verified. |
| Deletion executor | Only proposed by untracked `0018`; no worker source exists | **VERIFY_BEFORE_DECISION** deployment model, lease recovery, execution identity, and service-role boundary. |

## 9. Security and access-path review

| Access path | Current evidence and controls | Current deletion-state check | Future requirement |
|---|---|---|---|
| Application list | `src/app/dashboard/applications/page.tsx` → `listDashboardApplications` → `list_dashboard_applications` | None; migration `0012` has no deletion field. | Add database predicate excluding deleted applications; preserve recruiter/admin visibility rules. |
| Application detail | `[applicationId]/page.tsx` → `readDashboardApplication` → `read_dashboard_application` | None; route only validates UUID and `notFound()` on no row. | RPC must return no row for deleted applications; route must not expose tombstone/candidate data. |
| Dashboard metrics | `src/server/dashboard/queries.ts` → `read_dashboard_metrics` | No deletion-state field in `0012`. | Exclude deleted applications from counts and “awaiting” metrics. |
| Candidate summary | `read_dashboard_application` projects candidate name/email/contact fields; `CandidateSummary` renders them. | No deletion check. | Deleted application detail must be inaccessible; candidate remains available only through permitted candidate-level workflows, which are not implemented here. |
| Status changes | `src/server/applications/actions.ts` → `change_application_status`; migration `0007` `change_application_status` | No deletion-state concept. | Database guard must reject deleted/tombstone applications before locking/mutating. |
| Assignment | `src/server/applications/assignment.ts` → `assign_application`; admin-only client path | No deletion-state concept. | Reject deleted applications and prevent assignment controls from rendering. |
| Assessment creation/results | `0006` `create_assessment`, `persist_assessment_result`, `transition_assessment`; application queries expose results. | No deletion-state concept. | Reject new/changed assessments; hide retained results from ordinary reads. |
| Assessment override | `createAssessmentOverride` server action → `create_assessment_override` in `0016` | Validates active actor and assignment but no deletion marker. | Reject deleted applications before assessment/assignment checks complete. |
| CV access | No repository CV upload/access/signed URL implementation found. | No check exists. | Verify external implementation; block signed URLs and object access for deleted application IDs. |
| Processing enqueue/claim | `0008` RPCs and worker contract; no worker source. | No deletion marker. | Reject enqueue/claim and reconcile active leases/provider calls. |
| Email tasks | `0010` RPCs and dispatch intents; no worker source. | No deletion marker. | Cancel/block future sends and reconcile submitted/uncertain intents. |
| Integration approval/source | `src/server/integration-sync/approval-server.ts`, `source-adapter.ts`; `0009` admin checks | No deletion marker in approval/read source. | Reject approval/source reads and reconcile active tasks for deleted applications. |
| Recruiter/admin authentication | `requireActiveProfile()` and privileged server client; RPCs commonly revalidate profile | Authentication is present, deletion authorization absent. | Keep server-side auth, active role checks, assignment checks, and service-role-only executor RPCs. |
| Navigation/admin UI | `src/components/shell/navigation-config.ts` has no deletion history entry; no admin deletion route. | Not applicable. | Add permission-controlled admin history only after database contract is stable. |

## 10. Unverified assumptions and production verification requirements

The following cannot be confirmed from this repository:

1. Whether a Supabase Storage bucket exists, its name, privacy, object paths, policies, and delete permissions.
2. Whether a separate public application route or upload service exists outside this repository.
3. Which runtime claims processing, email, and integration jobs, and how it handles cancellation or provider uncertainty.
4. Whether n8n has any database or Supabase credentials; no credentials were inspected or exposed.
5. Whether Google Sheets rows can be deleted/redacted by application ID and how ambiguous provider responses are reconciled.
6. Whether Gemini/Gmail operations can be cancelled or only reconciled after submission.
7. Which consent, assessment, history, delivery, and integration evidence must legally be retained.
8. Whether a deleted candidate/job application may be resubmitted under the existing unique `(candidate_id, job_id)` constraint.
9. Whether production has other exports, analytics, caches, notifications, logs, backups, or provider destinations not represented in this repository.
10. Whether the untracked `0018` file has ever been applied anywhere. Git state only proves it is untracked in this workspace.

Production verification must be performed without exposing secrets: inspect metadata, policies, deployed RPC definitions, worker configuration, provider capabilities, and retention/legal requirements through authorised operational channels.

## 11. Recommended technical decisions

1. **RECOMMENDATION:** preserve the candidate row and candidate fields; never cascade or delete candidate data for application deletion.
2. **RECOMMENDATION:** preserve the application UUID as an inaccessible tombstone and use a separate deletion lifecycle marker rather than changing the established recruitment status enum during Phase 1.
3. **RECOMMENDATION:** retain restrictive FKs; perform explicit dependency-aware cleanup/anonymisation instead of weakening constraints.
4. **RECOMMENDATION:** treat CV object removal and `cv_versions` metadata removal as separate, verified stages.
5. **RECOMMENDATION:** delete extracted text and unnecessary application answers; retain consent, assessment, history, override, email, integration, and activity evidence only after legal/minimisation review.
6. **RECOMMENDATION:** block execution on active processing, pending/uncertain email, active integration, unresolved reconciliation, or unsupported external deletion.
7. **RECOMMENDATION:** use database-enforced guards on every read/write/worker path, not only UI hiding or server-action checks.
8. **RECOMMENDATION:** make deletion audit and execution evidence append-only with allow-listed categories and bounded sanitised errors.
9. **RECOMMENDATION:** do not place Supabase service-role credentials in browser code or n8n; use a trusted server-only executor after the execution contract is reviewed.
10. **RECOMMENDATION:** do not replace the unapproved `0018` draft until the retention matrix, FK plan, Storage verification, worker model, and security tests are approved.

## 12. Outstanding questions and risks

- Is candidate linkage on a retained application tombstone acceptable under the approved privacy/legal basis?
- Which assessment fields are legitimate recruitment evidence, and which CV-derived content must be removed?
- Can immutable consent/history/override records be minimised without violating their evidentiary purpose?
- How will a sent email be treated when external recall is impossible?
- What exact provider evidence is sufficient to mark a Google Sheets operation reconciled?
- How are orphaned Storage objects discovered if `cv_versions` metadata is removed?
- What happens to a processing worker that has already sent a Gemini request when deletion is approved?
- Does the external system have an application identifier that is stable enough for redaction/deletion?
- What is the recovery process after a server crash between Storage deletion and database finalisation?
- How will ordinary candidate views behave when one application is deleted but the candidate remains?
- What retention and access controls apply to deletion reasons, admin identities, provider IDs, and reconciliation evidence?

Primary technical risks are external-operation uncertainty, raw CV-derived data remaining in assessments/logs/integration payloads, restrictive foreign-key ordering, missing deletion guards on existing RPCs, and the absence of a verified executor runtime.

## 13. Evidence index

### Database migrations

- `supabase/migrations/0002_profiles_and_agency.sql`: profiles and agency settings, restrictive staff FK.
- `supabase/migrations/0003_jobs_and_versions.sql`: jobs, immutable job versions, criteria/questions, publication guards.
- `supabase/migrations/0004_candidates_and_applications.sql`: candidates, applications, application checks/FKs, `create_application`, `validate_application_job_version`.
- `supabase/migrations/0005_cv_answers_and_consent.sql`: CV versions, answers, consent, validation and immutability functions.
- `supabase/migrations/0006_assessments_and_overrides.sql`: assessments, overrides, composite FKs, creation/result/transition guards, delete/update protection.
- `supabase/migrations/0007_history_and_audit.sql`: status history, assignment history, activity logs, `history_audit_prevent_change`, status/assignment/audit helpers.
- `supabase/migrations/0008_processing_jobs.sql`: queue schema, leases, `enqueue_processing_job`, claim, recovery, completion/retry/failure RPCs.
- `supabase/migrations/0009_integration_sync.sql`: destinations, sync tasks, attempts, reconciliations, payload validation, snapshot/history guards, claim and reconciliation RPCs.
- `supabase/migrations/0010_email_tasks.sql`: email tasks, dispatch intents, approval/cancel/claim/retry/recovery/reconciliation RPCs and identity guards.
- `supabase/migrations/0011_authentication_profile_lookup.sql`: `read_profile_for_auth_user`.
- `supabase/migrations/0012_dashboard_metrics_and_read_rpcs.sql`: dashboard metrics/list/detail RPCs.
- `supabase/migrations/0013_secure_assessment_override_authorization.sql`: assessment override authorisation replacement.
- `supabase/migrations/0014_extend_application_assessment_history.sql`: assessment-history read projection replacement.
- `supabase/migrations/0015_assignment_history_identities.sql`: assignment-history identity projection in `read_dashboard_application`.
- `supabase/migrations/0016_assessment_override_idempotency.sql`: override idempotency key and five-argument override RPC.
- `supabase/migrations/0017_remove_legacy_assessment_override_rpc.sql`: removes legacy override signature.
- `supabase/migrations/0018_application_deletion_workflow.sql`: untracked, unapproved draft inspected for proposed deletion tables/RPCs/triggers only.

### Application source

- `src/lib/auth/server.ts`: active-profile authentication and role helpers.
- `src/lib/supabase/privileged-server.ts`: server-only service-role client.
- `src/server/applications/queries.ts`: dashboard list/detail RPC callers and response parsers.
- `src/server/applications/actions.ts`: status, assessment override, and pre-existing untracked-worktree deletion action additions.
- `src/server/applications/assignment.ts`: assignment mutation caller.
- `src/app/dashboard/applications/page.tsx`: application list route.
- `src/app/dashboard/applications/[applicationId]/page.tsx`: application detail route.
- `src/server/integration-sync/approval-server.ts`: integration approval server boundary.
- `src/server/integration-sync/source-adapter.ts`: authoritative integration source validation.
- `src/components/shell/navigation-config.ts`: current navigation; no deletion history route.

### Supporting evidence

- `docs/XK_Recruiter_Dashboard_TRD_v1.0.md` and `docs/XK_Recruiter_Dashboard_System_Architecture_Database_Schema_v1.0.md`: documented Storage/integration intent, not proof of deployed implementation.
- `package.json`: confirms Supabase client dependencies and absence of a dedicated worker/storage package.
- `tests/`: existing contract coverage for assessment, assignment, and integration workflows; no deletion Phase 1 or execution tests.

## 14. Phase 1 completion statement

The repository evidence is sufficient to identify the application dependency graph, field-level retention candidates, current access paths, and major blockers. It is not sufficient to approve destructive finalisation SQL. Storage configuration, worker deployment, provider capabilities, external data destinations, and legal/compliance retention decisions remain mandatory inputs before replacing the unapproved `0018` draft.
