# XK Recruiter Dashboard — Project Status and Four-Day Roadmap

Audit date: 23 December 2026  
Audit scope: repository-only review of the current worktree; no database, deployment, or external-system access was used.  
Product benchmark: a recruiter can authenticate, manage jobs and applications, obtain and review AI assessments, make human decisions, and operate the recruitment pipeline.

Evidence labels used below:

- **Implemented:** present in source or SQL.
- **Tested:** supported by a checked-in automated test that passed locally.
- **Production-verified:** confirmed against a live deployment or database. No item received this label in this audit.
- **Unverified:** cannot be established from repository evidence.
- **Missing:** no implementation was found in the inspected repository.
- **Broken:** a defect was confirmed by inspection or a failing check.

## 1. Executive Summary

The repository contains a functional-looking Next.js 16.5 App Router shell for an authenticated recruiter dashboard. The strongest implemented slice is application review: authenticated dashboard reads, candidate/job detail projection, status changes, administrator assignment, assessment-history display, and idempotent human assessment overrides. Seventy checked-in contract tests pass and TypeScript typechecking passes.

It is not yet a demonstration-ready end-to-end recruiter product. The UI exposes no job creation/edit/publish workflow, no public application intake, no candidate creation, no CV upload or parsing, no worker or AI provider integration, no email dispatch, no admin deletion-review page, and no production deployment evidence. The database migrations describe substantially more capability than the application exposes, and the live schema is entirely unverified.

The immediate release decision should therefore be: **do not claim production readiness or a complete MVP until the live schema and environment are verified and the missing recruiter entry flow is either implemented or explicitly removed from the demonstration scope.** A credible four-day demonstration can focus on a seeded, read/review workflow, but it cannot honestly demonstrate a recruiter creating a job, receiving an application, uploading a CV, or triggering AI screening from this repository as it stands.

## 2. Current Product Status

### Product benchmark assessment

| Requirement | Status | Evidence and limitation |
|---|---|---|
| Secure login | **Partial / unverified in production** | Supabase password sign-in in `src/server/auth/actions.ts`, session refresh in `src/proxy.ts`, active-profile lookup and role checks in `src/lib/auth/server.ts`; no live Auth or deployment verification. |
| Create and manage job openings | **Missing in UI** | `src/app/dashboard/jobs/page.tsx` and `[jobId]/page.tsx` are read-only; `src/server/jobs/queries.ts` contains only list/read RPC calls. SQL has publication/version helpers, but no application action or form is present. |
| Receive candidate applications | **Missing from this app** | Application read RPCs exist, but there is no public application route, candidate form, application-create action, API route, or webhook receiver. `0004` contains database creation logic only. |
| View candidate/application details | **Implemented; tested by contract tests** | `/dashboard/applications`, `/dashboard/applications/[applicationId]`, typed parsers, candidate/job projection, status/assignment/history components. Depends on unverified live RPCs. |
| Submit CVs for AI screening | **Missing from this app; database design only** | CV and processing tables/functions exist in `0005` and `0008`; no upload, Storage adapter, parser, provider call, worker, or enqueue UI exists in `src`. |
| View AI assessments linked to candidate/job/application | **Partial; tested at projection/UI contract level** | Assessment history is read and rendered in `application-assessment-history.tsx`; no evidence that an assessment is produced end-to-end or that production data matches the projection. |
| Human review and decisions | **Implemented; tested** | Assessment override form and `createAssessmentOverride` action use the five-argument idempotent RPC contract. Application status action supports database statuses and reason validation. |
| Shortlist, reject, and pipeline management | **Partial; tested at source-contract level** | Status mutation and history exist. No recruiter-facing create/intake flow, bulk operations, notifications, or complete pipeline activity experience exists. |
| Track recruitment activity on dashboard | **Partial; unverified in production** | `/dashboard` reads `read_dashboard_metrics`; metrics UI exists. The metric set and live function definition are not verified. |
| Appropriate admin controls | **Partial** | Admin-only assignment is implemented. Deletion actions were added in the worktree, but there is no admin deletion route/UI and the deletion migration is untracked and unverified. Settings, reports, candidate/talent-pool administration, and other admin navigation are marked “Soon”. |
| Reliable processing | **Unverified / missing application worker** | Durable queue SQL is present, but no worker, scheduler, monitoring, recovery process, or operational runbook is in this repository. |
| Working production deployment | **Unverified** | No deployment configuration, CI/CD workflow, production URL, live schema snapshot, migration ledger export, or smoke-test result is present. |

### Current practical maturity

The current product is best classified as an **authenticated review-dashboard prototype with database-backed contracts**, not a complete MVP. The application is most demonstrable when the database is already populated with jobs, applications, assessments, profiles, and histories.

## 3. Project Development History

Git history shows a short, concentrated build period:

| Date | Commit | Apparent phase |
|---|---|---|
| 3 Dec | `93949ac` | Project planning documentation and Git setup. |
| 4 Dec | `c94c167` | Next.js application scaffold. |
| 6 Dec | `5d364f7` | UI foundation/showcase. |
| 18 Dec | `71a051d` | Large unqualified implementation change; exact scope requires commit diff review rather than relying on the message. |
| 18 Dec | `4f59822` | Migration 0013 added. |
| 19 Dec | `1d66fd9` | Recruiter dashboard Phase D improvements. |
| 19 Dec | `65b7c31` | Migration 0016 assessment-override idempotency. |

The current worktree is dirty. Relevant changes are not part of `HEAD`:

- Modified: `package.json`, `package-lock.json`, `src/server/applications/actions.ts`.
- Untracked: `supabase/migrations/0018_application_deletion_workflow.sql`, deletion design/preflight documents, migration audit/verification documents, `migration-review-0001-0017.tar.gz`, and `supabase/.temp/`.
- The package change adds `supabase` as a dev dependency. The application-actions change adds deletion request/decision/cancellation server actions. Neither is proven committed, deployed, or backed by a complete UI/executor.

The repository documentation is more expansive than the implementation. The PRD/TRD and architecture documents specify public application intake, CV processing, AI assessment, workers, n8n, Sheets, email, security, and deployment requirements, but the corresponding production paths are not present in `src`.

## 4. Existing Technical Architecture

### Frontend and routing

The app uses the Next.js App Router under `src/app` with route groups and dynamic segments:

- `/` landing page.
- `/sign-in` Supabase password sign-in.
- `/dashboard` metrics overview.
- `/dashboard/jobs` and `/dashboard/jobs/[jobId]` read-only jobs list/detail.
- `/dashboard/applications` and `/dashboard/applications/[applicationId]` application list/detail, filters, pagination, status changes, assignment, assessment history, and audit-history display.

Pages are predominantly server components. Client components are used for forms, navigation, dialogs, and interactive assessment/status/assignment controls. Loading and error boundaries exist for the dashboard, jobs, and applications sections.

### Authentication and authorization

`src/proxy.ts` uses `@supabase/ssr` to refresh/read the session and redirects unauthenticated dashboard requests. `src/lib/auth/server.ts` verifies the Auth user and loads an active `profiles` row through the service-role-only `read_profile_for_auth_user` RPC. `requireRole`, `requireAdmin`, and `requireRecruiter` provide application checks.

Most data access uses a server-only service-role client and passes the verified profile ID to narrow RPCs. This is a deliberate trust boundary, but it makes the RPC definitions and grants critical: service-role use bypasses RLS, so every RPC must repeat actor, role, active-state, agency, and object checks. Those live definitions were not verified.

### Supabase and database

The local SQL sequence `0001`–`0017` defines foundation helpers, profiles/agency, jobs and versions, candidates/applications, CV/answers/consent, assessments/overrides, history/audit, processing jobs, integration sync, email tasks, authentication lookup, dashboard reads, secure override authorization, extended history projection, assignment identities, idempotent overrides, and legacy override removal.

The application currently calls at least `read_profile_for_auth_user`, `read_dashboard_metrics`, `list_dashboard_jobs`, `read_dashboard_job`, `list_dashboard_applications`, `read_dashboard_application`, `list_active_recruiters`, `change_application_status`, `assign_application`, and the five-argument `create_assessment_override`. No live function body, grant, RLS policy, extension, or migration-ledger state is available for comparison.

### Integrations and background processing

The repository includes an integration-sync approval service and canonicalization/source-adapter modules under `src/server/integration-sync`. These validate authoritative source records, canonicalize JSON, and call approval RPCs. They are not a complete Google Sheets or n8n runtime: no webhook route, provider client, scheduler, deployed worker, or credential configuration is present. Similar database-only capability exists for processing and email queues.

### Storage

No `supabase.storage.from(...)`, upload route, bucket policy, signed URL, CV parser, or storage cleanup adapter was found. Documentation describes these as future/required architecture, not as verified capability.

## 5. Feature-by-Feature Implementation Audit

### Authentication and shell — Partial

Implemented: sign-in/sign-out server actions, session middleware/proxy, active profile and role checks, responsive shell, admin/recruiter navigation filtering, loading/error states. Evidence: `src/proxy.ts`, `src/lib/auth/server.ts`, `src/server/auth/actions.ts`, `src/app/(auth)/sign-in/*`, `src/components/shell/*`.

Gaps: no password reset, invitation/onboarding, profile management, explicit rate-limit evidence, MFA, or production Auth configuration. The `next` query parameter is set by the proxy but the sign-in action always redirects to `/dashboard`; intended post-login destination is not preserved.

Classification: **Partial; production behavior unverified.**

### Dashboard metrics — Partial

`src/app/dashboard/page.tsx` calls `readDashboardMetrics`, and `src/components/dashboard/dashboard-metrics.tsx` renders the returned values. The server parser rejects malformed RPC responses. There is no realtime update, date-range filter, activity feed, or production result evidence.

Classification: **Partial / unverified.**

### Jobs — Partial, read-only

The list/detail experience supports search, status filtering, pagination, current version and draft-version display, application counts, and filtered back navigation. Evidence: `src/app/dashboard/jobs/*`, `src/components/jobs/*`, `src/server/jobs/queries.ts`.

Missing: create job, edit draft, criteria/question editing, publish, pause, close, archive, default recruiter assignment, validation UI, and mutation actions. SQL `0003` contains relevant database functions, but no app workflow consumes them.

Classification: **Partial.**

### Applications and candidates — Partial

Application list/detail reads are substantial and include typed validation, candidate summary, applied job-version snapshot, status history, assignment history, assessment history, filters, pagination, and direct-detail not-found handling. Status changes are persisted through a server action and trusted RPC. Admin assignment is implemented through a separate server action and RPC.

Missing: public application form, candidate creation/merge, manual application entry, CV upload, answer capture, consent capture, application creation, recruiter self-service assignment if required, bulk operations, and applicant-facing confirmation.

Classification: **Partial; review slice tested, intake slice missing.**

### Assessments and human review — Partial

Assessment history is rendered with assessment number, status, provider/model, score, recommendation, review flags, timestamps, and override history. Eligible completed/manual-review assessments can receive a reasoned override. The action uses a request UUID and the five-argument idempotent function from migration `0016`; the contract suite covers validation and retry behavior.

Missing/unverified: no assessment enqueue UI, CV extraction, provider request, structured response validation at runtime, failure/retry UI, worker, provider credentials, or end-to-end assessment creation. The app can display existing assessment rows but cannot demonstrate how they are produced.

Classification: **Partial; human review implemented/tested, AI production flow missing/unverified.**

### Recruitment pipeline — Partial

The status action exposes all locally declared statuses and requires reasons for rejected, withdrawn, and on-hold transitions. History is displayed. There is no explicit pipeline board, transition policy UX, bulk status management, notifications, or dashboard activity timeline.

Classification: **Partial.**

### Admin and deletion work — Partial and not release-ready

Admin assignment is implemented. The dirty worktree adds `requestApplicationDeletion`, `decideApplicationDeletion`, and `cancelApplicationDeletion` to `src/server/applications/actions.ts`, and contains untracked `0018_application_deletion_workflow.sql` plus design documents. There is no `/dashboard/admin/deletions` page, query, component, executor, Storage adapter, or integration reconciliation implementation. The local review explicitly says the deletion migration must not be treated as production capability.

Classification: **Partial design/action draft; unverified and not suitable for demonstration.**

### Testing and validation — Partial

The checked-in Node contract suite passed 70 tests. It covers source/migration contracts for assessment history, status actions, overrides, integration canonicalization/approval, recovery contracts, navigation, and assignment. TypeScript typecheck passed. These tests do not exercise a browser, a running application, Supabase, Storage, n8n, an AI provider, email, or production deployment.

The package scripts reference named phase/integration tests, but there is no single `test` script and the repository does not show a CI workflow. The default README is still scaffold text and does not document the actual app, environment, database setup, test commands, or release procedure.

Classification: **Partial; good contract coverage for recent slices, weak system-level coverage.**

## 6. Database and Migration Status

### Local migration chain

The local `0001`–`0017` chain is internally ordered and the application source expects the `0016` five-argument idempotent override API. `0017` drops the old four-argument overload only after a compatibility period. The local baseline audit (`docs/supabase-migration-baseline-audit.md`) correctly concludes that live reflection is **UNVERIFIED for every migration**.

There is no authoritative production catalog snapshot, `supabase_migrations.schema_migrations` export, `pg_dump`, applied-migration report, or deployment record in the repository. The inspection SQL in `docs/supabase-migration-baseline-verification.sql` is read-only and explicitly does not assert production state.

### Highest-risk migration issue

The `0016`/`0017` boundary is release-sensitive:

1. `0016` adds idempotency storage and the five-argument override RPC.
2. Existing application instances and external callers must use the five-argument function.
3. `0017` removes the four-argument overload.

Source inspection finds no current four-argument call, but cannot rule out old deployments, workers, scripts, n8n workflows, or other clients. Do not baseline, repair migration history, or apply `0017` based only on local source.

### Migration 0018

`supabase/migrations/0018_application_deletion_workflow.sql` is untracked. It is accompanied by design and preflight documents, but no application UI, executor, external cleanup adapter, or complete test suite. It is outside the established `0001`–`0017` baseline and must remain an explicitly reviewed future change until production prerequisites, retention policy, and worker behavior are verified.

## 7. Security and Data Integrity Assessment

### Strengths evidenced in code

- Server-only modules mark privileged clients and integration modules with `server-only` where appropriate.
- Browser actions derive actor identity from `requireActiveProfile()` rather than trusting a submitted actor ID.
- RPC result shapes are validated in the status, assignment, override, and read-query paths.
- Generic user-facing errors avoid exposing raw database errors.
- Assessment override idempotency is designed to prevent duplicate side effects and is covered by contract tests.
- The source adapter rejects malformed UUIDs, dates, scores, recommendations, mappings, and incomplete authoritative records.

### Release-relevant concerns

- Service-role RPCs are a high-impact trust boundary. Live ownership, `SECURITY DEFINER`, `search_path`, grants, and internal authorization checks are unknown.
- RLS and Storage policies are not verified. The app cannot claim agency isolation from source code alone.
- The proxy checks Auth presence, while `requireActiveProfile` checks profile state; direct action/RPC and stale-session behavior need integration tests.
- Sign-in ignores the proxy-provided `next` destination.
- There is no visible rate limiting, abuse control, upload size/type validation, malware handling, or public application boundary because intake is missing.
- Data integrity of application/CV/assessment/queue relationships is only described by local SQL, not confirmed in the target database.
- A deletion feature is being drafted while ordinary readers and workers have no deletion-state guard in the application repository; it must not be enabled by partial migration alone.
- No worker is present to enforce queue leases, retries, or external side-effect reconciliation.

## 8. Integrations and Automation Status

| Area | Local evidence | Status |
|---|---|---|
| n8n | Archived/current contracts and source-side approval/canonicalization modules; no route, caller, workflow export, credentials, or deployment record. | **Designed/partial; unverified.** |
| Google Sheets | Integration sync schema and approval source projection; no Sheets client or deployed workflow. | **Designed/partial; unverified.** |
| AI provider | Assessment schema and design references; no provider SDK/client, prompt, worker, or credential use in `src`. | **Missing from app.** |
| CV Storage | CV schema references only; no bucket configuration, upload, signed URL, or delete adapter. | **Missing from app; production unknown.** |
| Email | `0010_email_tasks.sql` defines durable task/intents; no sender, provider client, worker, or notification UI. | **Database design only.** |
| Scheduling/recovery | SQL functions describe queue/recovery behavior; no scheduler/worker deployment. | **Unverified / operationally missing.** |

Environment placeholders in `.env.example` include `APP_ENV`, `NEXT_PUBLIC_APP_URL`, Supabase public keys, `SUPABASE_SERVICE_ROLE_KEY`, and optional n8n settings. Gemini, Gmail, and Sheets credentials are intentionally expected in n8n's credential manager. No environment audit proves that any target deployment has these values or that they belong to the correct isolated project.

## 9. Known Bugs and Incomplete Work

Confirmed or strongly evidenced incomplete work:

1. **No job-management mutations:** jobs can be viewed but not created or managed from the app.
2. **No candidate/application intake:** there is no public or manual application creation path.
3. **No CV/AI runtime:** database tables do not equal upload, parsing, provider screening, or worker capability.
4. **No production verification:** schema, migration history, RPC definitions, grants, RLS, Storage, credentials, and deployment are unknown.
5. **Deletion draft is incomplete:** actions and migration are untracked; no review UI/executor/guards/reconciliation path exists.
6. **Return URL bug:** `src/proxy.ts` sets `next`, but `src/server/auth/actions.ts` always redirects to `/dashboard` after sign-in.
7. **README is stale scaffold documentation:** it does not describe the actual routes, Supabase setup, migrations, tests, or four-day release constraints.
8. **No system-level acceptance tests:** passing contract tests do not prove a user can complete the benchmark workflow.

No production defect was confirmed because production was not accessed. Items that depend on the live database or deployment remain **unverified**, not proven broken.

## 10. Four-Day Development Roadmap

This plan is intentionally scoped to the 23–26 December 2026 window. It assumes an authorized Supabase/Vercel/n8n operator is available on Day 1. If live schema or required credentials cannot be verified on Day 1, the team must freeze scope to a seeded demonstration of the existing review dashboard and must not present the product as end-to-end production-ready.

### Day 1 — 23 December: baseline, blockers, and scope freeze

| Priority | Task and why | Evidence/dependencies | Acceptance criteria |
|---|---|---|---|
| P0 | Run the read-only production baseline verification for `0001`–`0017`; compare objects, function signatures/definitions, grants, RLS, extensions, and migration ledger. This prevents an unsafe migration or false demo. | `docs/supabase-migration-baseline-verification.sql`, local migrations, `docs/supabase-migration-baseline-audit.md`; requires read-only production access. | Saved catalog/ledger evidence; explicit go/no-go for current app; `0016`/`0017` caller compatibility decision. |
| P0 | Verify environment and deployment target: Supabase project, Auth user/profile, service-role secret handling, app URL, build/start command, and current deployed commit. | `.env.example`, `next.config.ts`, `package.json`; requires deployment access. | One known environment with a test admin and recruiter; no secret exposed to browser; smoke login works or blocker recorded. |
| P0 | Choose the demonstration scope. Recommended scope is seeded review workflow unless intake and worker infrastructure already exists outside this repo. | Product owner decision; current route inventory. | Written scope freeze naming flows that will and will not be demonstrated. |
| P1 | Run the 70 contract tests and typecheck in the release environment; resolve any environment-specific failure. | `tests/*.test.mjs`, `npm run typecheck`. | Test output archived; typecheck clean; known lint/build outcome recorded. |
| P1 | Prepare seeded, non-sensitive demo records if permitted and verify list/detail/metrics against the target schema. | `supabase/phase-d-synthetic-seed.sql` (review before execution); production/demo approval required. | Admin and recruiter can see only their permitted records; no real candidate data used for demo. |
| P2 | Update README/release notes and remove stale claims from the demo script. | `README.md`; documentation-only unless scope expands. | A new contributor can run the known commands and understand the verified scope. |

### Day 2 — 24 December: core recruiter experience

| Priority | Task and why | Dependencies | Acceptance criteria |
|---|---|---|---|
| P0 | If the demo requires it, implement the smallest job create/edit/publish flow using existing SQL contracts; otherwise explicitly defer it. This is the largest gap in the stated MVP. | Day 1 schema verification; existing job SQL/RPC signatures; product scope freeze. | Recruiter/admin can create a valid draft, publish it, see it in jobs, and reopen it; invalid transitions show safe errors. |
| P0 | Make application review demonstrable: verify list/detail, filters, pagination, status changes, assignment, and history with seeded records. | Live RPC parity and profiles. | A recruiter completes review/status flow; admin assignment is restricted; cross-agency/direct-ID checks fail safely. |
| P1 | Fix sign-in return path and any discovered shell/accessibility issues. | Auth smoke test. | Protected deep link returns user to intended route after successful sign-in; sign-out and inactive profile behavior are verified. |
| P1 | Add only the minimum missing review affordance needed by the demo, such as a clear “needs human review” queue/filter, if supported by existing RPC data. | Existing assessment projection. | Reviewer can find and act on manual-review applications without pretending the AI pipeline is live. |
| P2 | Defer talent pool, interviews, reports, settings, bulk operations, and visual redesign. | None. | Deferred list is explicit and not represented as completed navigation. |

### Day 3 — 25 December: AI screening, human review, and automation

| Priority | Task and why | Dependencies | Acceptance criteria |
|---|---|---|---|
| P0 | Verify whether a real worker/provider exists outside this repository. Do not invent a fake production integration. | n8n/deployment owner, provider credentials, queue/RPC verification. | Either a documented external worker is tested end-to-end, or AI screening is marked unavailable and excluded from the demo claim. |
| P0 | If the worker exists, run one synthetic CV through Storage → queue → extraction → provider → assessment persistence → application detail. | Verified private bucket, provider, worker, and safe synthetic data. | Assessment is linked to the expected application, candidate, CV version, and job version; failure/retry state is observable. |
| P1 | Validate the human review path against completed and manual-review assessments, including override retry/idempotency and status decision. | Day 1 live RPC parity; existing tests. | Same request retry creates no duplicate override; reviewer action and reason appear in history. |
| P1 | Verify integration/email behavior only if a real sandbox workflow is available. | n8n credentials and approved test destination. | One approved sync/email test is traceable; no real candidate data or unintended external side effect. |
| P0 | Keep deletion work out of the release unless its migration, policy, UI, executor, Storage behavior, worker guards, and tests are all separately approved. | Deletion design docs and production policy. | No partial deletion capability is reachable in the demo; untracked `0018` remains clearly non-release. |

### Day 4 — 26 December: end-to-end testing, critical fixes, and production verification

| Priority | Task and why | Dependencies | Acceptance criteria |
|---|---|---|---|
| P0 | Run the frozen demo script from a clean checkout/build against the target environment. | All prior P0 work. | Login → dashboard → jobs → applications → detail → review/status completes without manual database edits. |
| P0 | Run authorization/data-isolation checks with admin, recruiter, inactive, unauthenticated, wrong-agency, and direct-ID cases. | Test accounts and verified schema. | Unauthorized records/actions are denied; no sensitive data leaks in UI or logs. |
| P0 | Verify production deployment, health, error boundaries, environment variables, and rollback commit. | Deployment access. | Deployed commit is identified; smoke tests pass; rollback procedure is known; no unverified migration is described as applied. |
| P1 | Fix only release-blocking defects discovered by the script; rerun contract tests, typecheck, lint/build, and smoke tests. | Timeboxed triage. | All release checks have recorded results; deferred issues are documented. |
| P1 | Capture a concise evidence pack: commit, environment, schema verification result, test output, demo limitations, and known risks. | Product owner/DBA sign-off. | Handover is reproducible by the next developer/operator. |
| P2 | Do not add new product areas on the last day. | Scope freeze. | No new untested feature enters the release candidate. |

### Must complete before demonstration

- Establish the target environment and test accounts.
- Verify the live schema/RPC contract used by the dashboard.
- Decide whether the demo is seeded review-only or includes a real intake/AI path.
- Demonstrate authentication, dashboard, application list/detail, status change, and human review with permitted data.
- Record the exact limitations; do not call database-only designs “working integrations”.

### Should complete if time permits

- Minimal job draft/publish flow.
- Sign-in return-path fix.
- Needs-human-review filter/queue.
- Clean deployment smoke test and release evidence pack.

### Safely defer

Public application intake, CV parsing/provider automation if no worker is available, talent pool, interviews, reports, settings, email UX, full Google Sheets lifecycle, deletion workflow, realtime updates, bulk operations, and non-critical visual polish.

## 11. Post-MVP Development Backlog

1. Public job/application intake with validation, consent, answers, duplicate handling, and applicant confirmation.
2. Secure private CV upload, format/size/malware controls, versioning, extraction, and retryable processing.
3. Production AI provider adapter with structured output validation, prompt/model/version provenance, failure states, and human-review safeguards.
4. Queue workers, scheduling, lease recovery, observability, dead-letter/reconciliation procedures, and operational alerts.
5. n8n/Google Sheets sync deployment, credentials, approval workflow, idempotency, reconciliation, and external-failure handling.
6. Durable email dispatch, approval, cancellation, provider delivery evidence, and notification UI.
7. Job authoring/version publishing and recruiter/admin management.
8. Candidate/talent-pool, interviews, reports, settings, and bulk actions.
9. Application deletion only after retention/legal policy and all external/worker guards are approved; include tombstone visibility rules and recovery.
10. Browser E2E, database integration, security, accessibility, performance, backup/restore, and deployment tests.
11. Production runbook, monitoring, CI/CD, migration discipline, incident response, and README replacement.

## 12. Critical Risks and Unresolved Questions

### Critical risks

- **Migration-history/schema drift:** all local migration reflection is unverified; baselining or applying `0017` without catalog/caller evidence can break overrides or conceal drift.
- **Production versus local mismatch:** source calls specific RPC signatures, but no live definitions/grants/policies are available.
- **Missing worker ownership:** no repository worker claims processing, email, or integration tasks. Who runs these functions in production?
- **CV and personal-data handling:** Storage, parsing, retention, access, and cleanup are not implemented or verified.
- **AI reliability:** no end-to-end provider call, output validation, retry, or human-review failure path is present.
- **External side effects:** Sheets, n8n, and email are design/database contracts, not verified runtime integrations.
- **Deletion safety:** untracked `0018` and deletion actions are incomplete and must not be enabled partially.
- **Deployment confidence:** no CI, production URL, deployment commit, environment audit, or rollback evidence is present.

### Questions requiring an owner

1. Which Supabase project/environment is the release target, and can its catalog be inspected read-only?
2. Are migrations `0001`–`0017` applied, manually reproduced, or absent in that project?
3. Is any deployed caller still using the four-argument assessment override RPC?
4. Is a worker already deployed outside this repository? If yes, where is its source, version, queue contract, and runbook?
5. Is the four-day deliverable a seeded dashboard demonstration or a true end-to-end public application product?
6. What provider, Storage bucket, n8n workflow, Sheets destination, and email sandbox are approved for testing?
7. What retention/legal decisions govern CVs, extracted text, answers, assessments, histories, sync snapshots, and deletion audit records?
8. Who signs off on schema parity, security isolation, and production readiness?

## 13. Recommended Immediate Next Action

Run the read-only production baseline verification and save its output as a release evidence artifact. Compare it with `supabase/migrations/0001`–`0017`, especially the `0012`/`0014`/`0015` application-detail projection and the `0016`/`0017` assessment-override transition. In parallel, confirm whether an external worker and provider pipeline actually exist.

After that evidence is available, freeze the four-day scope. If the live environment and worker are not available, demonstrate the existing seeded review dashboard honestly and defer intake/AI rather than presenting unverified database design as working product capability.

## 14. Evidence Appendix — Important File Paths, Functions, Routes and Tests

### Routes and pages

- `src/app/(auth)/sign-in/page.tsx`
- `src/app/(auth)/sign-in/sign-in-form.tsx`
- `src/app/dashboard/page.tsx`
- `src/app/dashboard/layout.tsx`
- `src/app/dashboard/jobs/page.tsx`
- `src/app/dashboard/jobs/[jobId]/page.tsx`
- `src/app/dashboard/applications/page.tsx`
- `src/app/dashboard/applications/[applicationId]/page.tsx`
- `src/proxy.ts`

### Server/auth/data functions

- `src/lib/auth/server.ts`: `requireUser`, `requireActiveProfile`, `requireRole`, `requireAdmin`, `requireRecruiter`.
- `src/lib/supabase/server.ts`: cookie-backed user client.
- `src/lib/supabase/privileged-server.ts`: server-only service-role client.
- `src/server/auth/actions.ts`: `signIn`, `signOut`.
- `src/server/dashboard/queries.ts`: dashboard metrics RPC read/parser.
- `src/server/jobs/queries.ts`: dashboard job list/detail RPC reads/parsers.
- `src/server/applications/queries.ts`: application list/detail parsers and RPC reads.
- `src/server/applications/actions.ts`: status changes, assessment overrides, and dirty-worktree deletion actions.
- `src/server/applications/assignment.ts`: admin assignment action.
- `src/server/integration-sync/*`: canonicalization, authoritative source read, and approval service.

### Database and migration evidence

- `supabase/migrations/0001_foundation_helpers.sql` through `0017_remove_legacy_assessment_override_rpc.sql`.
- `supabase/migrations/0018_application_deletion_workflow.sql`: untracked draft; not treated as release evidence.
- `docs/supabase-migration-baseline-audit.md`: repository-only baseline conclusion.
- `docs/supabase-migration-baseline-verification.sql`: read-only production inspection script.
- `docs/application-deletion-technical-design-review.md`: deletion design review and explicit warnings about untracked work.
- `supabase/phase-d-synthetic-seed.sql`: synthetic seed candidate; execution requires environment approval.

### Tests and verification commands

- `tests/*.test.mjs`: 70 contract tests passed in this audit with `node --conditions=react-server --test --test-isolation=none tests/*.test.mjs`.
- `npm run typecheck`: passed (`tsc --noEmit`).
- `npm run lint` and `npm run build`: invoked during the audit, but the available command output ended after startup without a reliable completion/exit result; neither is claimed as passed here.
- No browser E2E, live Supabase integration, Storage, n8n, AI-provider, email, or deployment smoke test was found.

### Configuration and project state

- `.env.example`: required/optional environment contract.
- `next.config.ts`: Next.js 16.5 cache-components/partial-prefetching and Tailwind Turbopack configuration.
- `package.json`: scripts and dependency set; no single test script or CI configuration is present.
- `README.md`: stale create-next-app scaffold documentation.
- `git status --short`: dirty worktree described in Section 3; existing changes were not modified by this audit.
