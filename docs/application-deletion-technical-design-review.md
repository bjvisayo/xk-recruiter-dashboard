# XK Recruiter Dashboard — Application Deletion Technical Design Review

## Review scope and evidence

This is a read-only design audit against the agreed Phase D application-only deletion specification. The review inspected migrations `0001`–`0017`, the untracked `supabase/migrations/0018_application_deletion_workflow.sql`, the current server actions and queries, dashboard routes/components, integration-sync code, tests, package dependencies, and the existing architecture/TRD documentation.

The untracked `0018` file and the extra deletion actions in `src/server/applications/actions.ts` were present before this review. They are not treated as an approved implementation. Existing migrations and source files remain unchanged.

## Executive summary

The agreed workflow is not currently implemented. The tracked application has ordinary application listing/detail, assignment, status, assessment, and integration-approval functionality, but no deletion request UI, administrator review UI, deletion history view, trusted deletion executor, Storage deletion integration, or deletion-aware dashboard filtering.

The untracked `0018_application_deletion_workflow.sql` is a partial design attempt. It correctly recognizes the central invariant—retain the application row as a tombstone and never delete the shared candidate—and includes request, approval, cancellation, audit, attempt, blocker, and two-phase execution concepts. It must not be applied as-is. Important gaps include incomplete rejection attribution, no failed-execution recovery/finalizer, no append-only enforcement for the new audit tables, no assessment/history anonymisation policy, no verified Storage capability, and no changes to the existing read/assignment/status/processing RPCs that would make the tombstone inaccessible and immutable across all paths.

Recommended architecture:

1. Add a database-owned deletion lifecycle and immutable tombstone contract in a new migration beginning at `0018`.
2. Keep `candidates`, `jobs`, `job_versions`, staff profiles, and required legal/audit evidence. Delete application-owned answers and CV metadata only after the trusted executor has verified external file deletion. Remove CV objects from a verified private Storage bucket through a server-only adapter.
3. Redact or remove application-derived assessment payloads and personal integration/email payloads according to an explicit retention policy; do not silently retain raw CV-derived data in assessments, logs, or external sheets.
4. Make every application read, write, assignment, status, assessment, queue, and integration RPC reject deleted applications, while allowing only the controlled tombstone finalizer to update the deletion fields.
5. Use a server-only executor with a lease, idempotency key, explicit blocker reconciliation, Storage result recording, safe retry/recovery, and a final database transaction. Browser actions may request, decide, or cancel through narrowly scoped RPCs; they may never execute deletion.

## Current implementation findings

### Existing functionality

- Authentication is server-side in `src/lib/auth/server.ts`. `requireActiveProfile()` obtains the authenticated Supabase user and validates an active `profiles` row through `read_profile_for_auth_user`.
- Server-side mutations use `createSupabasePrivilegedServerClient()` from `src/lib/supabase/privileged-server.ts`. The service-role key is server-only, but the current pattern passes a caller-supplied profile ID into RPCs; every new RPC must revalidate the actor and operation authorization in the database.
- `applications` is a separate entity from `candidates` in `supabase/migrations/0004_candidates_and_applications.sql`. The application has restrictive foreign keys to the candidate, job, applied job version, assigned recruiter, and creator.
- Application-owned CV versions and answers are in `0005`; consent records link both candidate and application and are immutable through an existing trigger.
- Assessments and assessment overrides are application-scoped in `0006`; assessment rows are protected from deletion by `assessments_prevent_delete()`.
- Status history, assignment history, and activity logs are application-linked and use `ON DELETE RESTRICT` in `0007`. Existing audit/history protection prevents modification of those rows.
- Durable CV extraction/assessment jobs are in `0008`, with queue claims, leases, retries, recovery, and terminal states.
- Google Sheets integration state, attempts, and reconciliations are in `0009`. Existing code in `src/server/integration-sync/` supports approval-source reading and approval, but not deletion or row erasure.
- Email tasks and dispatch intents are in `0010`; the schema records provider submission and uncertain outcomes, but the application contains no deletion-specific email reconciliation worker.
- Dashboard application listing/detail uses `list_dashboard_applications` and `read_dashboard_application` through `src/server/applications/queries.ts`. The RPC implementations in `0012` and `0015` do not have a deletion-state predicate because no tracked deletion state exists.
- Current routes are `src/app/dashboard/applications/page.tsx` and `src/app/dashboard/applications/[applicationId]/page.tsx`. There is no `/dashboard/admin/deletions` route or deletion-history component. Navigation in `src/components/shell/navigation-config.ts` has no deletion-history item.
- Existing tests are contract tests for assignment, status changes, assessment overrides, and integration synchronization. There are no deletion workflow tests.

### Missing functionality

- No tracked database table, column, RPC, trigger, or policy implements deletion requests or approvals.
- No tracked UI lets an authorised recruiter/admin submit a deletion request, lets an independent admin approve/reject it, or lets a requester/admin cancel a pending request.
- No tracked code executes Storage deletion or records a verified Storage result.
- No trusted deletion worker or server-only executor exists. The only current server action additions are the untracked-worktree-adjacent deletion action calls in `src/server/applications/actions.ts`; they call RPCs that only exist in the untracked `0018` draft.
- No existing dashboard RPC filters out deleted applications, and no existing application detail route has a deletion-specific not-found/tombstone guard.
- Existing assignment, status, assessment, processing, email, and integration operations have not been made deletion-aware.
- No admin-only deletion audit/history projection exists.
- No repository evidence verifies a configured Supabase Storage bucket, bucket name, Storage policies, signed URL behavior, or the capability of the Google Sheets integration to delete or redact an external row.

### Findings on the untracked `0018` draft

The draft is useful as an architectural starting point, but it is not production-ready:

- It adds `applications.deletion_state`, `deleted_at`, and `deleted_by_request_id`, which is directionally correct. It leaves the ordinary `status` unchanged, however, so all status readers and writers must explicitly honor `deletion_state`; otherwise a tombstone can continue to look like a live rejected/shortlisted application.
- `finalize_application_deletion()` removes `application_answers` and `cv_versions`, redacts some terminal email fields, and clears selected application fields. It does not remove or redact assessments, assessment overrides, consent records, status history, assignment history, activity logs, integration snapshots, or email dispatch metadata. Those records may contain personal or CV-derived information and need an explicit per-record retention decision.
- The new request table has `approved_by` and `approved_at` only. A rejected request therefore does not record the rejecting administrator and decision timestamp in dedicated columns, even though the specification requires that evidence.
- The audit tables have no database trigger preventing `UPDATE` or `DELETE`. Revoking direct grants is helpful, but append-only behavior must be enforced in the database, including against future privileged code mistakes.
- `application_deletion_audit_insert()` accepts arbitrary JSON categories without a schema or allow-list. It must reject CV contents, signed URLs, credentials, candidate data, provider payloads, and other sensitive values.
- `execute_application_deletion()` changes the request to `executing` and returns Storage paths, expecting a trusted server to delete files before calling `finalize_application_deletion()`. There is no RPC to record a partial/uncertain Storage failure, no lease expiry/recovery transition for a crashed executor, and no safe finalizer for a subset of successfully deleted objects.
- The executor allows `approved`, `blocked`, and `failed`, but the draft does not define how `failed` is created, what evidence is required, or how an uncertain external result is resolved.
- The processing blocker query treats `needs_manual_review` as a blocker but does not stop, cancel, or reconcile the corresponding jobs. The workflow needs an explicit policy for queued jobs, leased jobs, already-submitted provider calls, and retry waits.
- The integration blocker query references task state, but no Google Sheets deletion/redaction operation exists in the repository. A successful database deletion cannot imply external erasure.
- Email tasks that are `sent` or `cancelled` are redacted in the database, but provider-delivered email cannot be recalled. Dispatch intents and reconciliation metadata remain. This is acceptable only if the retention policy explicitly permits delivery evidence and excludes unnecessary payload/recipient data.
- The draft adds child insert/update guards for several tables but not delete guards. More importantly, existing RPCs and triggers must be reviewed so a deleted application cannot be reassigned, status-transitioned, assessed, queued, or reopened through an alternate path.
- The draft does not update `read_dashboard_application`, `list_dashboard_applications`, dashboard metrics, assignment, status, assessment, queue, email, or integration RPCs. Applying only the draft would not meet the visibility or prevention acceptance criteria.
- The draft has no admin audit-history detail RPC, pagination contract, or redacted output contract. `list_application_deletion_requests()` returns request reason and requester name; the admin view needs a deliberate sensitive-field policy.

## Database dependency analysis

### Primary application and shared relationships

`applications` (`0004`) is the tombstone anchor. It has restrictive references to:

| Relationship | Delete policy | Design consequence |
|---|---|---|
| `applications.candidate_id → candidates.id` | `RESTRICT` | Never delete the candidate. This preserves the shared profile even when it has only one application. |
| `applications.job_id → jobs.id` | `RESTRICT` | Never delete or alter job data as part of application deletion. |
| `(applications.applied_job_version_id, job_id) → job_versions` | `RESTRICT` | Preserve the immutable job version used as application evidence. |
| `assigned_recruiter_id → profiles.id` | `RESTRICT` | Clear assignment on the tombstone; do not delete staff profiles. |
| `created_by → profiles.id` | `RESTRICT` | Clear only if policy permits; otherwise retain as restricted audit attribution. Do not delete staff profiles. |

The unique `(candidate_id, job_id)` constraint means a tombstone continues to occupy the candidate/job combination. That is safer for historical integrity, but product policy must decide whether a new application for the same candidate/job may ever be submitted after deletion. The default recommendation is to preserve the uniqueness invariant and require an explicit administrative exception, rather than silently permitting duplicate historical applications.

### Application-owned and application-linked tables

| Table | Recommended treatment | Reason / dependency |
|---|---|---|
| `cv_versions` (`0005`) | Delete metadata after verified object deletion; do not retain `storage_path`, filename, extracted text, hash, or extraction error unless a documented legal need exists. | Direct application data; restrictive FK from application and composite references from assessments/jobs. Final deletion must be ordered after assessments/processing references are handled. |
| Supabase Storage CV objects | Delete through a server-only adapter after enumerating and validating paths. | No bucket or Storage API usage is present in the repo; capability and bucket name are unresolved. |
| `application_answers` (`0005`) | Delete. | Application-specific answers are unnecessary after deletion; restrictive FK requires explicit deletion before the tombstone remains. |
| `consent_records` (`0005`) | Retain only the minimum legal/compliance evidence, with a policy decision on whether `application_id` and candidate identity are necessary. | Records are immutable and linked to both candidate and application with `RESTRICT`. Deleting them may destroy proof of the processing basis; retaining them may preserve personal data. Do not make this choice implicitly in a migration. |
| `assessments` (`0006`) | Remove raw CV-derived fields and personal payloads; retain only a minimal anonymised evidence record if required. | `raw_output`, `criterion_results`, strengths/gaps, screening questions, and errors can contain personal data. Assessment rows are currently protected from delete and have child overrides. |
| `assessment_overrides` (`0006`, `0016`) | Retain only anonymised decision/audit evidence where required; remove reason text and identity if not necessary. | Overrides are append-only/protected and reference both assessment and application. Their idempotency key is not a deletion audit substitute. |
| `application_status_history` (`0007`) | Retain a minimal anonymised timeline if legally required; otherwise redact reasons/identity and add a deletion event through a controlled audit path. | Existing FK is `RESTRICT`; history is explicitly designed as evidence and is protected from mutation. |
| `assignment_history` (`0007`, `0015`) | Retain minimal assignment evidence only if needed; clear or anonymise recruiter identity and free-text reason where policy allows. | Existing FKs to profiles are `RESTRICT`; detail RPC currently projects recruiter identities. |
| `activity_logs` (`0007`) | Retain deletion lifecycle events and required security evidence; redact application personal data in summary/metadata. | Append-only helper exists, but current action set must be extended in a future migration. `entity_id` can remain the tombstone ID without exposing details in ordinary views. |
| `processing_jobs` (`0008`) | Stop/reconcile active work; retain sanitized attempt outcome where required; do not leave claimable work attached to a deleted application. | Restrictive FKs to application, CV version, and assessment. Existing worker RPCs must reject deleted applications and prevent new enqueue/claim. |
| `integration_sync_tasks` and child attempts/reconciliations (`0009`) | Resolve, cancel, or reconcile before deletion; retain sanitized external-operation evidence. | All relevant FKs are restrictive. External Sheets deletion is not implemented or verified. An uncertain provider outcome must block completion. |
| `email_tasks` and `email_dispatch_intents` (`0010`) | Cancel unsent work; redact unnecessary recipient/payload content after terminal delivery; retain only required delivery evidence. | A sent email cannot be recalled. Dispatch intents include provider IDs and reconciliation metadata, which require a retention policy. |
| `application_deletion_*` (untracked `0018`) | Replace with the approved design in future migration(s), not apply as-is. | The workflow tables themselves are the deletion audit and must be retained, append-only, and permission-controlled. |

### Candidate preservation

The deletion transaction must never execute `DELETE FROM candidates`. It must not clear or overwrite candidate profile fields merely because one application is deleted. The candidate's other applications, current profile data, merge relationship, and candidate-level consent evidence remain outside the application-only scope. Every candidate-dependent read must be tested when the deleted application is the candidate's only application and when the candidate has multiple applications.

### Existing restrictive foreign keys and audit records

The current schema intentionally uses `ON DELETE RESTRICT` for application history, assessments, queues, integration tasks, and email tasks. The design should not weaken these constraints or use cascading deletes. Instead, the finalizer should perform an explicit dependency-ordered cleanup or anonymisation, with preflight checks and a durable record of each category. Any retained row must continue to reference the tombstone and must not be exposed by ordinary application views.

## Recommended architecture

### Separation of responsibilities

1. A server action authenticates the session and calls a request/decision/cancellation RPC with the active profile ID obtained server-side. The RPC rechecks active profile, role, assignment, state, reason, and idempotency.
2. The request RPC allows an active recruiter only when `applications.assigned_recruiter_id` equals the requester; an active admin may request any active application. It locks the application and creates one pending request per idempotency key.
3. The decision RPC is admin-only, locks the request, rejects self-approval, records `decided_by` and `decided_at` for both approval and rejection, and never mutates application data.
4. The cancellation RPC allows the requester or an active admin only while pending, requires a reason, and appends a cancellation event. Approved/executing requests cannot use ordinary cancellation.
5. A trusted server-only executor claims approved work through a service-role-only RPC. The executor is not callable from browser code and is not delegated to an unverified n8n workflow. It rechecks the request, application, blockers, and execution lease.
6. The executor reconciles or stops database work, calls a verified Supabase Storage adapter, records the exact result categories without storing file contents or signed URLs, and invokes a finalizer only after all required external operations are confirmed.
7. The finalizer locks the request and application, performs explicit application-owned cleanup/anonymisation, marks the application tombstone, writes a completion attempt and audit event, and commits atomically. A separate recovery RPC handles expired executor leases and uncertain external outcomes.

### Authorisation boundary

The browser may submit only opaque IDs, reason text, and idempotency keys. It must not supply an actor identity that the database trusts without checking against the authenticated session. Existing server actions follow the privileged-RPC pattern, but the deletion RPCs must treat profile IDs as claims to validate, not credentials.

The executor and finalizer should be executable only by the service-role database connection used by a server-only process. Do not put the service-role key in browser bundles or n8n. If n8n is later used for scheduling, it should invoke a narrowly scoped authenticated endpoint or be granted only a non-destructive claim/reconciliation capability; it must not receive unrestricted database credentials.

### Tombstone contract

Use a dedicated `deletion_state = 'active' | 'deleted'` on `applications`, with a database check that synchronizes `deleted_at` and request ID. On completion:

- preserve the UUID primary key and a non-sensitive tombstone reference;
- clear assignment, source details, and unnecessary creator/withdrawal data according to the approved retention matrix;
- use a stable deleted status/state that all ordinary readers exclude;
- retain no candidate name, email, CV path, extracted text, or application answer in the tombstone;
- prevent all ordinary mutation, assignment, status transition, assessment, queue, email, and integration operations;
- permit only the controlled finalizer to perform the transition to deleted.

The finalizer must not use a general-purpose update path that can be called by normal staff or by an arbitrary service-role RPC.

## Proposed state machine

```text
pending ──approve──> approved ──claim/preflight──> executing ──success──> completed
   │                      │                           │
   ├─reject──────────────> rejected                   ├─block──> blocked ──retry──> executing
   └─cancel──────────────> cancelled                  ├─known failure──> failed ──retry──> executing
                                                       └─uncertain external result──> blocked
```

Rules:

- `pending`: request exists; requester or admin may cancel; only a different active admin may decide.
- `approved`: independent approval recorded; no application data is deleted; executor may claim it.
- `blocked`: a durable blocker code and sanitized evidence are recorded. Approval remains valid, but execution cannot continue until the blocker is reconciled.
- `executing`: a unique execution lease/key prevents concurrent execution. Ordinary cancellation is unavailable.
- `failed`: a recoverable, known failure with sanitized error code and attempt evidence. It may be retried by the trusted executor after policy checks.
- `completed`: tombstone and required cleanup committed. It is idempotent; a replay returns completed without repeating external work.
- `rejected` and `cancelled`: terminal request states with actor, reason, and timestamp. They do not alter application data.

The database should enforce legal transitions rather than relying only on TypeScript. An expired `executing` lease must move to `blocked` or `failed` through a recovery operation; it must never strand a request permanently.

## Proposed future migration boundaries (starting at `0018`)

No migration is being created or modified in this review. The following are design targets only. The existing untracked `0018_application_deletion_workflow.sql` must be reviewed/replaced, not assumed correct.

### `0018_application_deletion_foundation.sql`

- Add the application deletion state/tombstone columns and indexes.
- Add request, audit, and execution-attempt tables with explicit `decided_by`, `decided_at`, cancellation fields, lease fields, sanitized blocker/error fields, and idempotency constraints.
- Add allow-listed states/event types and append-only triggers.
- Add the request, decide, cancel, list-history, and controlled transition RPCs.
- Add audit action values through the existing migration-owned activity-log mechanism only if the retention policy permits those events.

### `0019_application_deletion_guards_and_retention.sql`

- Replace dashboard read RPCs and metrics to exclude `deletion_state = 'deleted'`.
- Guard assignment, status, assessment, override, processing enqueue/claim/complete/retry/fail, email creation/claim, and integration request/approval against deleted applications.
- Add controlled anonymisation/cleanup RPCs for assessments, histories, consent, email, integration, and application-owned data, based on the approved retention matrix.
- Add a dedicated admin-only deletion-history projection that never returns CV text, signed URLs, credentials, raw provider payloads, or unnecessary candidate data.

### `0020_application_deletion_executor_contract.sql`

- Add executor claim, preflight/block, start, record external result, recover lease, fail, and finalize RPCs.
- Make execution idempotent by request ID plus execution key, with concurrency locks and a replay-safe completed response.
- Define the exact Storage object result contract and sanitized category/error allow-list.

### `0021_application_deletion_storage_and_integration_reconciliation.sql` (only if verified necessary)

- Add no bucket configuration by assumption. This migration should only add database state needed after the actual Supabase Storage bucket and API capability are verified.
- Add integration reconciliation/deletion evidence only if Google Sheets capabilities and the operational policy are confirmed. If external deletion cannot be guaranteed, the workflow must remain blocked or explicitly retain a documented external record rather than claim completion.

## Proposed application files requiring future changes

These are not changes made by this review.

- `src/server/applications/actions.ts`: keep request/decision/cancellation actions, but validate RPC response shapes, use a server-generated idempotency key where appropriate, and avoid exposing database error details.
- `src/server/applications/queries.ts`: exclude deleted rows by contract and add a typed admin deletion-history query.
- `src/server/applications/assignment.ts`: surface the database guard and prevent assignment controls for tombstones.
- `src/server/applications/recruiter-queries.ts`: add admin-only deletion history access through a dedicated query module.
- `src/app/dashboard/applications/page.tsx`: rely on deletion-aware list RPCs; never render tombstones.
- `src/app/dashboard/applications/[applicationId]/page.tsx`: return `notFound()` for deleted applications and do not render candidate/application data.
- New `src/app/dashboard/admin/deletions/page.tsx` and supporting components: admin-only request review, state, reason, blocker, attempt, and sanitized audit history.
- `src/components/shell/navigation-config.ts`: add a deletion-history navigation entry for admins only, if product navigation requires it.
- New server-only deletion executor module, for example `src/server/application-deletion/executor.ts`: claim, preflight, Storage deletion, result recording, retry, and finalization. No browser import.
- New Storage adapter, for example `src/server/application-deletion/storage.ts`: verify bucket/path ownership and call Supabase Storage `remove` through the server-only client. This cannot be implemented until the bucket and policies are verified.
- `src/server/integration-sync/`: add only a reconciliation/blocker adapter if the external provider contract supports it; the current source adapter is approval-only.
- Processing/email worker integration: update the actual worker deployment, which is not present in this repository, so it stops claiming or creating work for deleted applications.
- New tests under `tests/`: request authorization, approval separation, cancellation, guards, executor recovery, Storage outcomes, and visibility.

## Storage, processing, email, and integration safeguards

### Storage

The repository contains no `supabase.storage.from(...)`, bucket creation, bucket policy, signed URL, or upload implementation. Documentation describes a private Supabase Storage bucket and paths such as `applications/{application_id}/cv/{cv_version_id}/{safe_filename}`, but documentation is not proof of deployed capability. Before implementation, verify the bucket name, private/public setting, object ownership, path normalization, delete API behavior, permissions of the server key, and whether object listing is needed for orphan cleanup.

The executor should load paths from trusted `cv_versions` rows, validate that every path belongs to the application namespace, call Storage removal server-side, record per-object success/failure without persisting signed URLs, and treat timeout/unknown results as blocked rather than successful. A later retry must be safe if an object was already removed.

### Processing

Preflight must inspect `processing_jobs` and the related `cv_versions`/`assessments` rows. Queued and retry-wait jobs should be atomically cancelled or marked deletion-blocked so they cannot be claimed. Processing jobs with an active lease or an already-submitted Gemini call require worker cooperation and may need to complete before cleanup. Unknown provider outcomes must block completion. Existing worker RPCs in `0008` need explicit deleted-application guards and a recovery path for a lease that is active when deletion is approved.

### Email

Pending/claimable email tasks must be cancelled or prevented from dispatching. Submitted or uncertain dispatch intents must be reconciled before completion; a sent message cannot be recalled. Retain only the minimum provider delivery evidence required by policy and redact recipient/payload fields that are not required. Never put message body, candidate data, credentials, or provider tokens in deletion audit records.

### Google Sheets integration

The current repository supports approval and synchronization evidence, not deletion. `integration_sync_tasks`, attempts, and reconciliations have restrictive foreign keys and can contain external row references and snapshots. There is no verified Google Sheets delete/redact capability in this codebase. A task with an active sync, processing lease, retry, reconciliation requirement, or uncertain provider result must block deletion until safely stopped/reconciled. If the provider cannot guarantee deletion or safe redaction, the product must choose a documented policy: retain the external record and report non-completion, or do not permit completion.

## Security and data-integrity risks

1. **Privilege confusion:** service-role clients bypass RLS; RPCs must perform all role, active-profile, assignment, state, and application checks themselves.
2. **Self-approval:** approval must lock the request and compare requester and approver IDs in the same transaction.
3. **Tombstone leakage:** all list/detail/metric RPCs and routes must exclude deleted state; a deleted row must not be discoverable through a direct UUID route.
4. **Alternate mutation paths:** assignment, status, assessment, override, queue, email, and sync RPCs must reject deleted applications, not only UI controls.
5. **Candidate destruction:** no cascade or candidate delete is permitted; test the only-application case.
6. **Raw derived data retention:** assessment JSON, extracted text, answer data, free-text reasons, email payloads, integration snapshots, and activity metadata may contain personal data even after CV deletion.
7. **External uncertainty:** Storage, Gemini, Gmail, and Sheets calls cannot be made atomically with Postgres. Unknown results must block and be recoverable.
8. **Crash after claim:** an executor crash between claim and finalization must be recoverable through a lease and attempt record.
9. **Audit tampering:** revoke grants and enforce append-only triggers; a privileged helper must not expose a generic update/delete path.
10. **Identifier reuse and uniqueness:** preserve the application UUID and candidate/job uniqueness semantics; decide explicitly whether a deleted application can ever be replaced.
11. **Error leakage:** return generic user messages and store only bounded, sanitized codes/summaries. Never log service keys, signed URLs, CV text, raw provider payloads, or credentials.
12. **Untracked implementation drift:** the current untracked `0018` and deletion action additions are not a reviewed, applied, or tested release. They must not be treated as production capability.

## Test plan

### Database/RPC authorization

- Active recruiter can request only an application assigned to that recruiter.
- Active recruiter is rejected for unassigned or differently assigned applications.
- Active admin can request any active application.
- Inactive staff and invalid roles are rejected for every operation.
- Request reason, rejection reason, and cancellation reason validation is enforced in the database.
- Idempotent request replay returns the original request only for the same key and semantic payload.
- A requester cannot approve or reject their own request.
- Rejected requests record the rejecting admin and timestamp.
- Requester can cancel only their own pending request; admin can cancel pending requests with a reason.
- Approved, executing, blocked, failed, and completed requests reject ordinary cancellation.

### Cleanup and integrity

- Candidate row and candidate-level data survive deletion, including when the application is the candidate's only application.
- Jobs, job versions, profiles, and required consent evidence follow the approved retention matrix.
- Answers, CV metadata, extracted text, assessments, overrides, history, activity, email, and integration records are deleted or anonymised exactly as specified.
- Tombstone retains only its UUID and approved minimum fields.
- Existing restrictive foreign keys remain intact; no cascade is introduced.
- Deleted applications cannot be assigned, transitioned, assessed, overridden, queued, emailed, synchronized, or reopened.

### External operations and recovery

- Queued, leased, retry-wait, and manually reviewable processing jobs block or stop safely.
- Pending email work is cancelled; submitted/uncertain email outcomes block until reconciled.
- Active, retrying, reconciling, and uncertain integration tasks block until reconciled.
- Storage removal succeeds, is retried idempotently, and treats already-missing objects as safe only with verified semantics.
- Storage timeout, partial removal, provider uncertainty, and executor crash create recoverable blocked/failed attempts and never mark completion.
- Concurrent executor calls serialize; duplicate execution keys cannot run cleanup twice.
- Replay after completion returns completed without deleting candidate data or producing duplicate audit events.

### Visibility and application tests

- Normal recruiter/admin lists, metrics, search, pagination, and direct detail routes omit deleted applications.
- Admin deletion history is visible only to active admins and is paginated, sanitized, and auditable.
- Browser bundles contain no service-role key and cannot call execution/finalizer RPCs.
- UI request, decision, cancellation, blocker, retry, and error states are covered.
- Contract tests assert every relevant RPC contains the deleted-state guard.

## Unresolved policy and infrastructure dependencies

- Which consent evidence must legally remain, and can its application link or candidate identity be anonymised?
- Which assessment scores, explanations, overrides, status history, assignment history, and activity records are legitimate retained evidence versus unnecessary personal data?
- May a candidate submit a new application to the same job after the old application is deleted, given the existing unique `(candidate_id, job_id)` constraint?
- What is the verified Supabase Storage bucket name, privacy setting, object path contract, and server-side delete permission?
- Is Storage object listing available and required to detect orphaned CV objects?
- Does the deployed Google Sheets integration support row deletion or redaction by the stored application ID, and how are uncertain provider outcomes reconciled?
- Which worker actually claims `processing_jobs`, `email_tasks`, and `integration_sync_tasks` in production? No worker implementation is present in this repository.
- Can n8n call a narrowly scoped authenticated server endpoint, or is a Vercel/Supabase scheduled worker required under the free-plan constraints?
- What retention period and access policy apply to deletion audit records, provider IDs, delivery evidence, and external reconciliation evidence?
- Is a separate admin deletion-history UI required in the first release, or may the initial release expose an admin-only server/API view while the UI is built?

## Initial Git findings and change confirmation

The required initial commands showed:

```text
 M src/server/applications/actions.ts
?? supabase/migrations/0018_application_deletion_workflow.sql
```

`git diff --stat` reported 68 added lines in `src/server/applications/actions.ts`. The diff adds deletion request, decision, and cancellation server actions. `0018_application_deletion_workflow.sql` is untracked and therefore was not included in the diff stat. No other modified or untracked files were reported by the initial `git status --short`.

Migrations `0012_dashboard_metrics_and_read_rpcs.sql` and `0014_extend_application_assessment_history.sql` were clean before this review: neither appeared in status and neither had a diff. They remain clean after the review. The modified actions file and untracked `0018` migration are unexplained pre-existing changes and were left untouched.

This review created only `docs/application-deletion-technical-design-review.md`. No existing source file, migration, configuration, test, documentation file, production data, or database schema was modified or applied.
