# XK Recruiter Dashboard

## Detailed Implementation Plan v1.0

**Project:** XK Recruiter Dashboard\
**Prepared by:** Xander Kreativ\
**Document status:** Implementation baseline\
**Related documents:** PRD v1.0, TRD v1.0, System Architecture &
Database Schema v1.0

------------------------------------------------------------------------

## 1. Purpose

This plan converts the approved product and technical decisions into a
sequence of small, verifiable implementation tasks.

The dashboard is intended to become a production-ready pilot for one
recruitment agency. It must connect to the user's existing n8n
AI-assisted CV screening workflow, use Supabase as its system of record,
and keep Google Sheets as a secondary synchronized destination.

This is not an instruction to generate the entire application in one
pass. Codex must work only on the current task, report what it changed,
run the relevant checks, and stop for review.

## 2. Rules for implementation

1.  Read the PRD, TRD, architecture/schema document, and this plan
    before implementation.
2.  Inspect the existing repository before changing files. Do not assume
    the repository is empty or that its framework is configured as
    expected.
3.  Do not replace, rebuild, or materially alter the working n8n
    workflow until its current inputs, outputs, credentials, nodes, and
    failure paths have been documented.
4.  Supabase is the source of truth. Google Sheets is a secondary
    integration and must never be required for a candidate record to be
    saved.
5.  Keep AI recommendations separate from actual recruitment pipeline
    status.
6.  Preserve assessment history. A reassessment creates a new assessment
    record; it does not overwrite an earlier result.
7.  Enforce important rules at the database/server level, not only in
    the browser.
8.  Never expose Supabase service-role keys, Gemini credentials, n8n
    credentials, or other secrets to client-side code.
9.  Do not use real candidate data in development or demo environments.
    Use synthetic records.
10. Do not add features, dependencies, abstractions, or visual effects
    without a clear requirement.
11. Use accessible, responsive UI patterns and provide loading, empty,
    success, and error states.
12. Update documentation when an implementation decision changes the
    approved architecture.
13. Do not mark a task complete merely because code was generated. Run
    checks and provide evidence.
14. Commit in small logical units after the user reviews a working
    checkpoint.

## 3. Definition of done for each task

A task is complete only when:

-   The requested behaviour is implemented within the agreed scope.
-   Existing functionality relevant to the task still works.
-   TypeScript, lint, and build checks pass where applicable.
-   Database migrations are included and reviewed where schema changes
    are needed.
-   Authorization and validation are handled on the server/database
    boundary.
-   Errors are handled deliberately; no silent failure or fake success
    state.
-   The developer has provided a concise summary, changed-file list,
    commands run, results, and any unresolved risks.
-   The user has reviewed the result before the next task begins.

## 4. Project operating rhythm

Suggested daily session: approximately one hour.

  -----------------------------------------------------------------------
  Time                                Activity
  ----------------------------------- -----------------------------------
  5 minutes                           Read the current task and its
                                      acceptance criteria

  35--40 minutes                      Implement one focused task with
                                      Codex

  10--15 minutes                      Run the checks, inspect the result,
                                      and test manually

  5 minutes                           Record what is complete and the
                                      next task
  -----------------------------------------------------------------------

If a task is too large for one session, split it. Do not rush to finish
it in one sitting.

### Recommended Git workflow

-   Keep a stable `main` branch.
-   Create a feature branch for each meaningful phase or group of
    related tasks.
-   Commit only after the user has reviewed the checkpoint.
-   Use clear commit messages, for example:
    -   `chore: establish application foundation`
    -   `feat: add agency authentication`
    -   `feat: add job management`
    -   `feat: add public application submission`
-   Do not combine unrelated changes into one commit.
-   Do not commit `.env` files, secrets, real CVs, or real candidate
    data.

------------------------------------------------------------------------

# 5. Implementation phases

## Phase 0 --- Repository and workflow discovery

**Objective:** Understand the current codebase and existing automation
before making changes.

### Task 0.1 --- Inspect the repository

Ask Codex to inspect and report:

-   Existing framework, language, package manager, and scripts.
-   Current directory structure and application entry points.
-   Existing UI components, styling system, and design conventions.
-   Existing Supabase setup, migrations, generated types, and
    environment variable names.
-   Existing authentication and authorization, if any.
-   Current deployment configuration.
-   Test, lint, type-check, and build commands.
-   Existing unfinished or broken areas that could affect the project.

**Acceptance criteria:**

-   Codex provides a factual repository report.
-   No files are modified.
-   It identifies conflicts between the current repository and the
    approved TRD.
-   It does not invent missing configuration.

### Task 0.2 --- Document the existing n8n workflow contract

Inspect the working CV screening workflow and document:

-   Trigger mechanism and expected payload.
-   Candidate/application identifiers currently available.
-   How job description and assessment criteria are supplied.
-   CV file or extracted text input format.
-   Extraction mechanism and supported file types.
-   Gemini model/configuration and prompt structure.
-   Expected structured output and validation.
-   Current Google Sheets destinations, tabs, headers, and routing
    rules.
-   Error handling, retries, and notification behaviour.
-   Credential dependencies and external service limits.

**Acceptance criteria:**

-   A workflow contract document exists.
-   Existing workflow behaviour is not changed.
-   Unknowns are explicitly marked for verification.
-   No secrets or credential values are copied into documentation.

### Task 0.3 --- Confirm the implementation baseline

Compare the repository and workflow audit against the PRD, TRD, and
architecture document.

Resolve only genuine blockers. Record any required changes in an
architecture decision log before implementation.

**Checkpoint 0:** User approves the repository audit and workflow
contract. No product feature development begins before this checkpoint.

------------------------------------------------------------------------

## Phase 1 --- Application foundation and secure environment

**Objective:** Establish a maintainable Next.js application foundation
with safe environment separation.

### Task 1.1 --- Establish or align the Next.js application

-   Use Next.js with TypeScript and the App Router, unless the existing
    repository already has an approved equivalent.
-   Confirm package manager and lockfile.
-   Configure strict TypeScript settings.
-   Configure ESLint and formatting conventions.
-   Establish a clear folder structure for routes, components,
    server-side logic, validation, and shared types.
-   Avoid adding libraries that are not needed.

**Acceptance criteria:** Development server, lint, type-check, and
production build run successfully.

### Task 1.2 --- Install and configure the UI foundation

-   Configure Tailwind CSS and shadcn/ui.
-   Establish design tokens for navy, coral, white, neutral surfaces,
    borders, and semantic states.
-   Use the approved brand palette: `#d56a48`, `#091625`, `#0e1a2b`.
-   Define typography, spacing, focus states, buttons, form controls,
    tables, dialogs, and status badges.
-   Avoid generic AI-generated dashboard styling, excessive rounded
    cards, random gradients, oversized headings, and decorative clutter.

**Acceptance criteria:** A small set of reusable components demonstrates
consistent styling and accessibility.

### Task 1.3 --- Configure environment variables and deployment separation

-   Define required environment variable names and document their
    purpose.
-   Add `.env.example` with placeholders only.
-   Ensure secrets are server-only.
-   Separate local development, synthetic demo, and production
    configuration.
-   Confirm Vercel deployment settings without exposing credentials.

**Acceptance criteria:** The application can start with documented local
configuration; no secret is committed or exposed to browser bundles.

### Task 1.4 --- Add application shell and navigation

Build the desktop-first responsive application shell:

-   Persistent left sidebar.
-   Header with agency identity and signed-in user menu.
-   Role-aware navigation placeholders: Overview, Jobs, Applications,
    Candidates/Talent Pool, Interviews, Reports, Notifications,
    Settings.
-   Hide or clearly mark routes that are not yet implemented; do not
    create fake working screens.
-   Mobile navigation that keeps essential actions usable.

**Acceptance criteria:** Shell works at desktop and mobile widths;
navigation does not expose admin-only destinations to recruiters.

**Checkpoint 1:** Foundation builds cleanly and the user approves the
visual direction before feature screens multiply.

------------------------------------------------------------------------

## Phase 2 --- Supabase schema, authentication, and authorization

**Objective:** Establish the database and access-control foundation
before building business workflows.

### Task 2.1 --- Create and review the initial Supabase project

-   Use a dedicated development Supabase project.
-   Configure Auth and a private CV Storage bucket.
-   Confirm region, project ownership, and backup options.
-   Keep demo and production environments separate.
-   Do not use production candidate data in development.

### Task 2.2 --- Implement database migrations

Implement the approved Phase 1 schema from the Architecture & Database
Schema document, including the core tables required for:

-   Profiles and agency settings.
-   Jobs and immutable job versions.
-   Job criteria and application questions.
-   Candidates and applications.
-   CV versions and application answers.
-   Assessments and assessment overrides.
-   Application status and assignment history.
-   Processing jobs and integration sync tasks.
-   Activity logs and consent records.

Do not blindly paste illustrative SQL. Review foreign keys, unique
constraints, indexes, check constraints, deletion behaviour, and
transaction boundaries.

**Acceptance criteria:**

-   Migrations apply cleanly to a fresh development database.
-   Candidate email normalization is consistent.
-   Duplicate application constraint exists for candidate + job.
-   Assessment and job-version history is preserved.
-   Appropriate indexes exist for expected search and filtering.
-   Schema changes are version-controlled.

### Task 2.3 --- Implement authentication

-   Use Supabase Auth.
-   Support invitation-only access; no public recruiter registration.
-   Implement login, logout, password reset, and invitation acceptance.
-   Create/maintain a profile linked to `auth.users`.
-   Handle inactive/deactivated accounts.
-   Protect authenticated dashboard routes.

### Task 2.4 --- Implement role and row-level security

Roles:

-   **Admin:** agency-wide access and administrative controls.
-   **Recruiter:** agency-wide read visibility as approved, but edits
    only to assigned applications unless explicitly granted additional
    access.

Implement and test:

-   RLS policies for each protected table.
-   Secure helper functions, if used, with fixed `search_path` and least
    privilege.
-   Server-side authorization for privileged mutations.
-   Protection against recruiters changing assignment, protected
    identity fields, job configuration, or user permissions.
-   Storage policies for private CV files.

Do not rely on hiding buttons or navigation as authorization.

### Task 2.5 --- Create an admin bootstrap process

Provide a safe, documented way to create the first Admin account. Do not
add a public "become admin" route or trust a client-supplied role.

**Acceptance criteria for Phase 2:**

-   Invitation-only login works.
-   Admin and Recruiter access rules are verified with separate test
    accounts.
-   Recruiters cannot edit unassigned applications.
-   Unauthorized users cannot access CV files or protected records.
-   RLS tests cover both allowed and denied actions.

**Checkpoint 2:** User reviews the schema and role tests. Do not proceed
to candidate workflows until access control is proven.

### Migration sequence continuity

The database implementation sequence remains:

- **Migration 0007 — history and audit:** preserve immutable history,
  migration-0007 actor types (`user` and `system`), and the approved audit
  action boundary.
- **Migration 0008 — processing jobs:** provide the assessment processing
  queue, claim-token and lease fencing, and expired processing-job recovery.
  `processing_jobs` is not reused for integration synchronization.
- **Migration 0009 — integration synchronization:** implement only after the
  approved design and preflight prerequisites are resolved. The active design
  reference is `XK_Recruiter_Dashboard_Migration_0009_Schema_Design_v1.3.md`,
  with v1.2 retained and incorporated by reference. Supabase remains the
  source of truth; integration destinations, sync tasks, immutable attempt
  history, and reconciliation history remain within the approved four-table
  boundary. Attempt-history insertion plus task transition, and
  reconciliation-history insertion plus task transition, must each be atomic.
  Normal worker mutations require an unexpired lease and matching claim token;
  expired-lease recovery uses a separate trusted authorization boundary and is
  not exposed through the ordinary n8n worker endpoint.
- **Migration 0010 — email tasks:** add the approved durable email-task model
  without weakening communication approval, idempotency, or worker fencing.
- **Migration 0011 — indexes and validation:** add the approved supporting
  indexes and validation constraints after the preceding table and state
  contracts are fixed.
- **Migration 0012 — authentication profiles:** add the approved profile and
  authentication completion work without replacing the migration-0007 actor
  model or trusting browser-supplied Admin identity.

No migration in this sequence is marked complete by this planning update.

------------------------------------------------------------------------

## Phase 3 --- Jobs and configurable application forms

**Objective:** Allow an Admin to create a job and publish its dedicated
application link.

### Task 3.1 --- Build job management

Implement:

-   Job list with status, title, creation date, and application count.
-   Create and edit job.
-   Job description and required information.
-   Assign recruiters.
-   Draft, Published, Paused, Closed, and Archived statuses.
-   Job detail view.
-   Search, filtering, and pagination appropriate to the expected
    volume.

### Task 3.2 --- Implement job versioning and assessment criteria

-   Save a version snapshot when assessment-affecting job details
    change.
-   Configure per-job criteria and weighting.
-   Configure per-job recommendation thresholds, with approved defaults.
-   Preserve the exact job version and thresholds used by every
    assessment.
-   Never rewrite old assessment results when a job description or
    threshold changes.

### Task 3.3 --- Build configurable application questions

Support the agreed field types:

-   Short text.
-   Long text.
-   Dropdown.
-   Yes/No.

For each question, Admin can set wording, required/optional, dropdown
options, and order.

Keep the form configuration simple. Do not build a general-purpose form
builder.

### Task 3.4 --- Generate dedicated application links

-   Generate a stable public application URL for each published job.
-   Associate submissions with the correct job ID on the server.
-   Do not trust a job ID or criteria payload supplied by the browser
    without server-side lookup and validation.
-   Paused, closed, and archived jobs must not accept new applications.

**Acceptance criteria:** Admin can create and publish a job with
criteria and custom questions; its public link loads the correct
application form.

**Checkpoint 3:** User tests job creation, publishing,
editing/versioning, and public-link behaviour.

------------------------------------------------------------------------

## Phase 4 --- Candidate profiles, CV handling, and application submission

**Objective:** Create reliable candidate and application records,
whether submitted publicly or entered manually.

### Task 4.1 --- Build the public application form

Include:

-   Candidate name and email.
-   Configurable phone field (required, optional, or hidden per job).
-   Optional location, LinkedIn URL, portfolio URL, and professional
    summary.
-   CV upload for PDF and DOCX.
-   Configured job questions.
-   Explicit consent checkbox for CV processing, including AI
    processing.
-   Accessible privacy notice link.
-   Clear validation and upload progress.
-   On-screen confirmation after successful submission.

Record consent timestamp and policy version. Do not imply a legal basis
that has not been confirmed by the agency.

### Task 4.2 --- Implement secure CV upload

-   Validate allowed file types and maximum file size on the server.
-   Store original CV in a private Supabase Storage bucket.
-   Use non-guessable storage paths.
-   Store metadata and version reference in the database.
-   Use short-lived signed URLs for authorized viewing/download.
-   Do not make CV files publicly accessible.
-   Handle upload failures without creating misleading successful
    applications.

### Task 4.3 --- Implement candidate identity and duplicate prevention

-   Normalize email consistently.
-   Reuse an existing candidate profile when the normalized email
    matches.
-   Allow the same candidate to apply to different jobs.
-   Block a second application for the same candidate and job.
-   Enforce the unique constraint in Supabase and handle the conflict
    gracefully in the UI.
-   Provide an Admin-controlled merge workflow for duplicate candidate
    profiles, preserving associated applications and history.

### Task 4.4 --- Build manual candidate registration

Allow authorized recruiters to:

-   Enter candidate details.
-   Select a job.
-   Record source: Website, LinkedIn, Email, or Manual Entry.
-   Upload PDF/DOCX CV.
-   Confirm candidate permission or record the appropriate declared
    processing basis.
-   Create or identify the candidate profile.
-   Create an application using the same underlying application rules as
    the public flow.

Manual registration must not bypass duplicate prevention or validation.

### Task 4.5 --- Implement CV text extraction and failure handling

-   Connect the extraction stage to the existing n8n workflow only after
    its contract is confirmed.
-   Verify PDF and DOCX extraction with representative test files.
-   Detect empty, corrupt, or unusable extracted text.
-   Do not send empty or corrupt text to Gemini.
-   Flag extraction failures for manual review.
-   Allow an authorized recruiter to upload a corrected CV or enter
    corrected extracted text, with an audit trail.

### Task 4.6 --- Add candidate and application screens

-   Candidate/Talent Pool list.
-   Application list in table-first layout.
-   Candidate profile view with applications across jobs.
-   Application detail page with candidate data, CV, answers, status,
    and activity.
-   Search, sorting, filtering, pagination, and clear empty states.

**Acceptance criteria:** Public and manual application paths both create
correct records, preserve CVs privately, prevent duplicates, and show
the application in the dashboard.

**Checkpoint 4:** Test both paths using synthetic candidate data and
multiple jobs before AI integration.

------------------------------------------------------------------------

## Phase 5 --- n8n and AI assessment integration

**Objective:** Connect the dashboard to the existing working AI
screening workflow without losing data or assessment history.

### Task 5.1 --- Define and validate the integration contract

Based on the Phase 0 workflow audit, agree on:

-   Secure trigger method.
-   Stable application and processing identifiers.
-   Job version, criteria, and question-answer payload.
-   CV file access method or extracted text format.
-   Structured Gemini output schema.
-   Completion callback or database update mechanism.
-   Error response and retry semantics.

The integration contract must be versioned and documented. Do not invent
a payload before inspecting the actual workflow.

### Task 5.2 --- Implement durable processing queue

-   Create processing task records in Supabase.
-   Enqueue assessment requests after application/CV validation.
-   Use idempotency keys to prevent duplicate processing.
-   Claim tasks atomically.
-   Support lease expiry and recovery for interrupted workers.
-   Track attempt count, timestamps, state, and safe error details.
-   Limit automatic retries to three total attempts unless testing
    justifies a different policy.
-   Prevent stale workers from overwriting a newer successful result.

### Task 5.3 --- Connect the existing n8n workflow

-   Store n8n credentials securely.
-   Pass only the required application data.
-   Retrieve the correct job description/version and criteria.
-   Retrieve CV content securely.
-   Keep Gemini as the initial provider.
-   Validate model output against a strict structured schema.
-   Record processing status and errors.
-   Keep the existing workflow's useful Google Sheets behaviour while
    moving authoritative records to Supabase.

### Task 5.4 --- Persist immutable assessments

Each assessment should record:

-   Application and CV version.
-   Job description/version and criteria snapshot.
-   Assessment timestamp and processing state.
-   Score and recommendation.
-   Criterion-level scores and supporting evidence.
-   Strengths and gaps.
-   Missing information requiring verification.
-   Screening questions, where generated.
-   AI provider/model metadata sufficient for traceability.
-   Safe processing/error metadata.

Never update an existing assessment with a reassessment result. Create a
new record.

### Task 5.5 --- Build assessment UI

Show:

-   Overall score from 0--100.
-   AI recommendation.
-   Criterion breakdown.
-   Evidence supporting each criterion.
-   Strengths and gaps.
-   Missing information requiring verification.
-   CV version and job-description version assessed.
-   Assessment date.
-   Previous assessment comparison.
-   Clear distinction between AI recommendation and actual recruitment
    status.

### Task 5.6 --- Add recruiter-triggered reassessment and overrides

-   Recruiter can trigger reassessment when authorized.
-   Reassessment creates a new immutable assessment.
-   Reassessment does not automatically change recruitment status.
-   Recruiter can record a separate human override with reason, actor,
    and timestamp.
-   Preserve the original AI result.

### Task 5.7 --- Handle AI failure and manual review

-   Retry transient failures within the defined limit.
-   Mark exhausted or non-retryable failures as Needs Manual Review.
-   Notify the appropriate recruiter.
-   Allow retry or manual review.
-   Record attempts and resolution.
-   Do not classify a failed assessment as a low score or rejection.

**Acceptance criteria:** A valid public or manual application can be
assessed by the existing n8n/Gemini workflow; results appear in Supabase
and the dashboard; reassessment history is preserved; failures are
visible and recoverable.

**Checkpoint 5:** Run successful, duplicate, malformed-output,
extraction-failure, timeout, and retry tests before building further
workflow features.

------------------------------------------------------------------------

## Phase 6 --- Recruitment pipeline, assignments, and Google Sheets synchronization

**Objective:** Give recruiters reliable control over the real
recruitment process and keep existing Sheets destinations synchronized.

### Task 6.1 --- Implement recruitment pipeline

Statuses:

-   New
-   Screening
-   Shortlisted
-   Interview Scheduled
-   Interviewed
-   Hired
-   Rejected
-   On Hold
-   Withdrawn, where applicable

Implement:

-   Authorized status updates.
-   Status history with actor and timestamp.
-   Human decision independent of AI recommendation.
-   Admin and Recruiter permission rules.
-   Confirmation for consequential actions where appropriate.

### Task 6.2 --- Implement application assignment

-   Admin assigns/reassigns applications to recruiters.
-   Assignment belongs to the application, not the candidate.
-   Record assignment history.
-   Recruiters can see the agency-wide pool as permitted but can edit
    only assigned applications unless extra access is granted.
-   Provide assigned-recruiter filters.

### Task 6.3 --- Implement asynchronous Google Sheets sync

-   Supabase remains the source of truth.
-   Use the approved references: Migration 0009 Schema Design v1.3,
    n8n Integration Contract v1.7.8, and the Migration 0009 Preflight Report.
-   Resolve the documented Migration 0009 implementation dependencies before
    writing SQL, including destination/snapshot identity, canonical payload
    and idempotency encoding, provider evidence guarantees, durable provider
    operation references, trusted RPC ownership/grants, recovery invocation,
    and retention/redaction rules. Do not silently decide unresolved items.
-   Sync corresponding records to the existing Talent Pool and Human
    Review sheets according to the audited mapping.
-   Preserve the existing routing meaning: Shortlist/Maybe to Talent
    Pool; Review for rejection/manual review to Human Review, subject to
    validation of the current workflow.
-   Use durable sync tasks, idempotency, retry, and sync status.
-   Keep `current_attempt_outcome` as the approved task projection field.
-   Preserve atomic attempt-history/task transitions and atomic
    reconciliation-history/task transitions.
-   Keep privileged table and RPC access server-side; n8n must not receive the
    Supabase service-role key, and browser clients receive no privileged table
    or RPC access.
-   A Sheets outage must never prevent saving an application or
    assessment.
-   Do not sync CV contents or files.
-   Avoid logging sensitive candidate data in error messages.

### Task 6.4 --- Show sync status

Display relevant integration state to Admins:

-   Pending.
-   Synced.
-   Failed / retry required.
-   Last successful sync time.
-   Safe error summary.

Provide a controlled retry action.

**Acceptance criteria:** Pipeline updates are auditable; assignment
permissions work; Sheets receives the correct records; sync failures can
be retried without data loss or duplicate rows.

**Checkpoint 6:** Compare Supabase records against both existing Sheets
destinations using synthetic test records.

------------------------------------------------------------------------

## Phase 7 --- Notifications, candidate email, and interviews

**Objective:** Complete the essential communication and scheduling
workflows.

### Task 7.1 --- Implement application confirmation email

-   Send a branded confirmation after a successful public application.
-   Include the job title and a concise receipt confirmation.
-   Use an approved agency template.
-   Record email task and delivery attempt status.
-   Avoid promises about response times unless the agency has approved
    them.

### Task 7.2 --- Implement in-dashboard notifications

Support relevant events such as:

-   New application.
-   Assessment completed.
-   Manual review required.
-   Application assigned.
-   Interview scheduled or changed.
-   CV extraction failure.
-   Google Sheets sync failure.

Include read/unread state, timestamp, role-aware delivery, and links to
relevant records.

### Task 7.3 --- Implement recruiter email notifications

Allow Admin to configure the initial event preferences for recruiters.
Keep the provider replaceable; Gmail is the initial provider through
n8n.

### Task 7.4 --- Implement interview scheduling

-   Date and time.
-   Online or in-person.
-   Meeting link or location.
-   Interviewer.
-   Notes.
-   Scheduled, Completed, Cancelled, or Rescheduled state.
-   Relevant notifications to recruiter and candidate.
-   Record changes in activity history.

Calendar integration is not part of the MVP.

### Task 7.5 --- Implement approval-based candidate communications

-   Use agency-branded reusable templates.
-   Support screening questions, interview invitation/reschedule, and
    application outcome.
-   For rejection, changing status prepares an email draft only.
-   Recruiter reviews/edits and explicitly approves sending.
-   Never send a rejection solely because of an AI recommendation.
-   Record the final content/template reference, approver, timestamp,
    and send result with appropriate access controls.

**Acceptance criteria:** Confirmation emails work; notification events
are visible; interview records and notifications work; rejection
communications require explicit human approval.

**Checkpoint 7:** Test email success/failure and approval paths using
controlled test recipients.

------------------------------------------------------------------------

## Phase 8 --- Overview, search, reporting, exports, and admin operations

**Objective:** Give the agency useful operational visibility without
building unnecessary analytics infrastructure.

### Task 8.1 --- Build role-aware overview

Admin overview may include:

-   Active applications.
-   New applications requiring attention.
-   Pending assessments.
-   Manual review queue.
-   Shortlisted and hired totals.
-   Upcoming interviews.
-   Recent activity.
-   Agency-wide workload indicators.

Recruiter overview must be permission-scoped and emphasize assigned
work.

### Task 8.2 --- Implement combined candidate/application search

Support agreed filters:

-   Name and email.
-   Skills/software and sector where structured data is available.
-   Job.
-   AI score and recommendation.
-   Recruitment status.
-   Assigned recruiter.
-   Source.
-   Date range.
-   Active/archived.

Use indexed server-side queries and pagination. Avoid loading the entire
candidate database into the browser.

### Task 8.3 --- Implement reports

Provide practical counts and conversion summaries:

-   Candidates and applications.
-   Applications per job.
-   Shortlisted, rejected, hired.
-   Pending assessments.
-   AI recommendation distribution.
-   Recruiter workload.
-   Candidate sources.
-   Pipeline conversion.

Keep AI assessment metrics distinct from actual hiring outcomes. Include
date, job, recruiter, and source filters where meaningful.

### Task 8.4 --- Implement CSV and XLSX exports

-   Export filtered candidate/application data.
-   Enforce the same authorization rules as the dashboard.
-   Exclude CV binary content and unnecessary sensitive fields.
-   Protect against spreadsheet formula injection.
-   Make export scope and applied filters clear.

### Task 8.5 --- Implement archive and restore

-   Archive applications independently of candidate profiles.
-   Archive candidates where appropriate.
-   Restore archived records with authorization.
-   Preserve assessments, notes, and activity history.
-   Do not use archive as a substitute for an approved deletion request.

### Task 8.6 --- Build Admin settings and user management

-   Invite users.
-   Assign Admin or Recruiter role.
-   Deactivate/reactivate accounts.
-   Configure agency branding and contact details.
-   Configure email and notification preferences.
-   Configure retention settings.
-   Keep sensitive integration credentials out of ordinary settings
    forms.

**Acceptance criteria:** Overview numbers reconcile with underlying
records; filters work together; exports respect permissions;
archive/restore preserves history; Admin settings are protected.

**Checkpoint 8:** Review the dashboard with realistic synthetic data and
verify counts against direct database queries.

------------------------------------------------------------------------

## Phase 9 --- Security, privacy, reliability, and production readiness

**Objective:** Prepare the pilot for real agency data and operational
use.

Some security and privacy work is foundational and must be implemented
earlier where relevant. This phase is the final systematic verification,
not permission to defer basic safeguards.

### Task 9.1 --- Complete security review

Review:

-   Authentication and session handling.
-   RLS policies and role boundaries.
-   Server-side input validation.
-   File upload validation and private storage.
-   Signed URL expiry and access.
-   Secret management.
-   Public form abuse controls and rate limiting.
-   Webhook authentication and replay/idempotency protection.
-   Audit log integrity.
-   Dependency vulnerabilities.
-   Error messages and sensitive-data leakage.

### Task 9.2 --- Implement candidate data request and deletion workflow

-   Provide an Admin-controlled request review.
-   Require explicit Admin approval before deletion.
-   Identify related applications, CVs, assessment data, and Sheets
    records.
-   Remove personal data and CVs as approved while retaining only a
    minimal non-identifying audit record where appropriate.
-   Document limitations involving external AI/email providers and
    backup expiry.
-   Do not claim that deletion from the live database instantly removes
    data from all external systems or backups.

### Task 9.3 --- Implement retention review workflow

-   Configure retention period per agency.
-   Identify records due for review.
-   Notify Admin.
-   Admin approves or declines deletion.
-   Process approved deletion across relevant database, storage, and
    Sheets records.
-   Log the decision and processing outcome.
-   Never automatically delete solely because the retention date has
    passed.

### Task 9.4 --- Implement operational health monitoring

Admin System Health should show relevant status for:

-   Supabase connectivity.
-   n8n executions and failures.
-   AI assessment processing.
-   CV extraction.
-   Gmail sending.
-   Google Sheets synchronization.
-   Recent errors and retry options.
-   Last successful processing/sync times.

Clearly distinguish dashboard failures from external provider failures.
Do not expose secrets or full sensitive payloads.

### Task 9.5 --- Verify backups and recovery

-   Configure daily database backups.
-   Configure daily CV file backups or continuous replication where
    practical.
-   Take an additional backup before major schema or deployment changes.
-   Define retention, recovery objectives, and ownership.
-   Test restoration of both database and CV files.
-   Document the recovery procedure.

### Task 9.6 --- Load, failure, and end-to-end testing

Test against the target of approximately 1,000 applications/month
without premature optimization.

Test:

-   Public application happy path.
-   Manual application happy path.
-   Duplicate application rejection.
-   Same candidate applying to different jobs.
-   CV upload and extraction failures.
-   n8n timeout and retry.
-   Invalid Gemini output.
-   Sheets outage and retry.
-   Email failure.
-   Recruiter assignment and authorization.
-   Reassessment and immutable history.
-   Status override and audit history.
-   Backup restoration.
-   Mobile usability for essential recruiter actions.

### Task 9.7 --- Production deployment checklist

-   Production Supabase project and private Storage bucket.
-   Production n8n credentials and workflow.
-   Production Gmail configuration and sending limits verified.
-   Production Google Sheets IDs and mappings verified.
-   Vercel environment variables configured.
-   Agency domain/subdomain configured.
-   Admin account bootstrapped securely.
-   Agency branding and approved email templates configured.
-   Privacy notice, consent wording, lawful basis, retention period, and
    contact details approved by the agency.
-   Synthetic test records removed before live launch.
-   Backup and monitoring checks completed.
-   Rollback and support contact documented.

**Checkpoint 9:** Agency signs off on the production pilot and
operational handover.

------------------------------------------------------------------------

# 6. Phase 1 production-pilot acceptance checklist

The first production pilot is not complete until the following
end-to-end scenarios pass.

## Public application

1.  Admin creates and publishes a job.
2.  The dashboard generates a dedicated application link.
3.  Candidate opens the link and sees the correct job details and
    questions.
4.  Candidate submits details, consent, answers, and a valid PDF/DOCX
    CV.
5.  The application and CV are stored securely in Supabase.
6.  A duplicate application for the same job is blocked.
7.  The same candidate can apply to a different job.
8.  CV text is extracted and validated.
9.  The correct job version and criteria are supplied to n8n.
10. Gemini assessment completes and is validated.
11. Assessment is saved as an immutable record.
12. Application appears in the dashboard.
13. Correct Google Sheets destination is updated asynchronously.
14. Recruiter can review the result and update the recruitment status.
15. Status history and relevant activity are recorded.
16. Candidate receives the approved application confirmation email.

## Manual candidate registration

1.  Recruiter enters candidate details and selects a job.
2.  Recruiter records source and processing basis.
3.  Recruiter uploads a PDF/DOCX CV.
4.  Duplicate identity/application rules are applied.
5.  Recruiter triggers AI assessment.
6.  The correct job version and criteria are supplied to n8n.
7.  Assessment is saved and displayed.
8.  Correct Google Sheets destination is synchronized.
9.  Recruiter can reassess without overwriting previous assessment.
10. Assignment and activity history are recorded.

## Failure scenarios

-   Invalid file type or oversized file is rejected safely.
-   Unusable extracted text is routed to manual review.
-   n8n/Gemini failure does not lose the application.
-   Retry does not create duplicate assessments or application records.
-   Sheets failure does not block dashboard operation.
-   Email failure is recorded and can be retried.
-   Recruiter cannot edit an unassigned application.
-   Deactivated users cannot continue accessing protected records.
-   AI recommendation cannot automatically reject a candidate.

------------------------------------------------------------------------

# 7. Codex execution protocol

Use the following prompt at the start of each task. Replace the
bracketed fields with the current task.

``` text
You are implementing the XK Recruiter Dashboard.

Before making changes:
1. Read the PRD, TRD, System Architecture & Database Schema, and Detailed Implementation Plan.
2. Inspect the relevant existing code and conventions.
3. Confirm the exact scope of this task and list any assumptions.
4. Identify security, data integrity, and regression risks.

Current task: [TASK ID AND TITLE]

Requirements:
- Implement only this task.
- Do not start later tasks or add unrelated features.
- Do not change the approved architecture without explaining why and requesting approval.
- Preserve existing working n8n behaviour unless this task explicitly requires a reviewed integration change.
- Keep secrets server-side.
- Enforce permissions and validation beyond the UI.
- Add or update tests for the behaviour.
- Do not use real candidate data.

Before finishing:
1. Run relevant tests, lint, type-check, and build checks.
2. Report the exact commands and results.
3. List changed and added files.
4. Explain any database migration or environment variable changes.
5. Identify incomplete work, risks, and manual verification steps.
6. Stop and wait for review. Do not proceed to the next task automatically.
```

### When Codex proposes a change to the architecture

Ask it to provide:

-   The problem with the approved design.
-   The proposed alternative.
-   Security and data-integrity implications.
-   Complexity and maintenance trade-offs.
-   Migration impact.
-   Whether the change is essential now or can wait.

Do not accept an architectural change simply because Codex says it is
cleaner or more modern.

------------------------------------------------------------------------

# 8. Recommended first development sessions

Do not begin with the dashboard UI or AI integration. Start by
understanding what already exists.

  -----------------------------------------------------------------------
  Session                 Work                    Expected result
  ----------------------- ----------------------- -----------------------
  1                       Task 0.1: repository    Accurate codebase
                          audit                   report

  2                       Task 0.2: n8n workflow  Existing workflow
                          audit                   contract

  3                       Task 0.3: compare and   Confirmed
                          approve baseline        implementation starting
                                                  point

  4                       Task 1.1: application   Clean local development
                          foundation              baseline

  5                       Task 1.2: UI foundation Approved design tokens
                                                  and components

  6                       Task 1.3: environment   Safe local
                          setup                   configuration

  7                       Task 1.4: application   Responsive navigation
                          shell                   shell
  -----------------------------------------------------------------------

These are suggested sessions, not fixed deadlines. If a task needs more
than one hour, continue it rather than skipping verification.

------------------------------------------------------------------------

# 9. Scope control: what not to build yet

To protect the pilot timeline, do not add these unless a real agency
requirement makes them necessary:

-   Multi-tenant SaaS architecture.
-   Candidate self-service accounts or CV replacement portal.
-   Public careers listing and job discovery portal.
-   Calendar provider integration.
-   WhatsApp automation.
-   Complex drag-and-drop form builder.
-   Advanced AI agent orchestration.
-   Automated candidate rejection.
-   Predictive hiring analytics.
-   Elaborate dashboards or charts that do not support a real decision.
-   Microservices or additional infrastructure without a demonstrated
    need.

The first objective is a reliable recruitment workflow that an agency
can use and pay for.

------------------------------------------------------------------------

# 10. Definition of a successful pilot

The pilot is successful when one agency can:

-   Create and publish jobs.
-   Receive public applications and register candidates manually.
-   Securely store candidate records and CVs.
-   Run AI-assisted screening through the existing n8n/Gemini workflow.
-   Review evidence and make human recruitment decisions.
-   Track applications through the recruitment pipeline.
-   Keep the existing Google Sheets destinations synchronized.
-   Communicate with candidates and manage interviews.
-   Control staff access and protect candidate information.
-   Recover from routine integration failures.
-   Operate the system with documented support and backup procedures.

The system should be dependable and commercially demonstrable before
adding advanced features.

------------------------------------------------------------------------

## 11. Immediate next action

**Next outstanding implementation task: resolve the approved Migration 0009
pre-implementation dependencies and prepare the migration-0009 implementation
review package.** This is documentation/design preparation only; it does not
authorize SQL creation or execution.

The package must verify the active references below against the repository and
record unresolved decisions without silently deciding them:

- Migration 0009 Schema Design v1.3;
- n8n Integration Contract v1.7.8;
- Migration 0009 Preflight Report;
- migrations 0001–0008.

Do not create Migration 0009 SQL or connect to Supabase until the user
approves the implementation package and all required dependencies are closed.
