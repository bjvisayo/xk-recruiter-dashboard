# XK Recruiter Dashboard --- Technical Requirements Document (TRD)

**Document version:** 1.0\
**Date:** 1 December 2026\
**Status:** Technical baseline for implementation planning\
**Related document:** XK Recruiter Dashboard PRD v1.0\
**Product owner:** Xander Kreativ

------------------------------------------------------------------------

## 1. Purpose and scope

This document translates the approved Product Requirements Document
(PRD) into a technical blueprint for the XK Recruiter Dashboard.

It defines the system architecture, application boundaries, data flow,
security expectations, integrations, processing reliability, deployment
model, and technical acceptance requirements. It is intended to guide
implementation with Codex and subsequent technical review.

This document is not a complete database schema or a task-by-task
implementation plan. Those are separate deliverables to be produced
after this TRD.

### 1.1 Product summary

The XK Recruiter Dashboard is a reusable recruitment-management
application for one recruitment agency per deployment. It provides a web
dashboard for managing jobs, candidates, applications, CVs, AI-assisted
assessments, recruitment stages, and related operational activity.

The application will connect to the user's existing n8n CV-screening
workflow. The existing Gemini assessment logic should be preserved where
practical and extended to support uploaded PDF/DOCX CVs, job-specific
criteria, structured assessment results, and Supabase persistence.

### 1.2 Technical goals

-   Deliver a production-ready pilot for one real recruitment agency.
-   Keep Supabase as the primary system of record.
-   Preserve and extend the existing n8n workflow rather than rebuilding
    it unnecessarily.
-   Make candidate and assessment processing reliable, observable, and
    recoverable.
-   Keep AI recommendations separate from human recruitment decisions.
-   Protect candidate personal information and CV documents.
-   Maintain a reusable master codebase that can be deployed
    independently for other agencies.
-   Support approximately 1,000 applications per month initially without
    premature infrastructure complexity.
-   Keep the architecture practical for a small team and incremental
    development.

### 1.3 Out of scope for this document

-   Final SQL definitions, exact indexes, constraints, and migrations
    (covered in the database schema deliverable).
-   Detailed page-by-page UI specifications (covered by the PRD and
    implementation plan).
-   A public careers listing page in Phase 1.
-   Calendar-provider integration in the initial release.
-   Multi-tenant SaaS architecture.
-   Rebuilding the existing AI workflow from scratch.
-   A complex drag-and-drop application-form builder.
-   Automatic hiring or rejection decisions based solely on AI output.

------------------------------------------------------------------------

## 2. Approved architecture decisions

The following decisions were confirmed during technical discovery and
are the baseline for this document.

  -----------------------------------------------------------------------
  \#                      Area                    Approved decision
  ----------------------- ----------------------- -----------------------
  1                       Backend architecture    Next.js full-stack
                                                  application with
                                                  Supabase and n8n

  2                       Server communication    Use both Next.js Server
                                                  Actions and Route
                                                  Handlers

  3                       CV upload               Direct browser upload
                                                  to private Supabase
                                                  Storage using
                                                  short-lived signed
                                                  upload URLs

  4                       CV text extraction      Perform extraction in
                                                  n8n

  5                       Next.js-to-n8n          Authenticated
                          communication           asynchronous webhooks,
                                                  backed by a durable
                                                  Supabase processing
                                                  queue

  6                       Live dashboard updates  Supabase Realtime, with
                                                  normal fetching as
                                                  initial and fallback
                                                  behaviour

  7                       Processing reliability  Database-backed queue,
                                                  automatic retry limits,
                                                  and manual recovery

  8                       Queue pickup            Scheduled n8n polling
                                                  with atomic job
                                                  claiming

  9                       AI output               Structured JSON
                                                  validated against a
                                                  defined schema

  10                      Assessment traceability Store a version
                                                  snapshot with every
                                                  assessment

  11                      Authorization           Enforce access in both
                                                  Next.js server logic
                                                  and Supabase Row Level
                                                  Security

  12                      Google Sheets           Asynchronous, retryable
                                                  synchronization through
                                                  n8n

  13                      Email                   Database-backed email
                                                  queue processed by n8n;
                                                  Gmail is the initial
                                                  provider

  14                      File security           Private storage, signed
                                                  access, validation,
                                                  secure retrieval,
                                                  minimization, and
                                                  access logging

  15                      Environments            Separate Development,
                                                  Demo, and Production
                                                  environments

  16                      n8n hosting             n8n Cloud for the first
                                                  production pilot,
                                                  keeping migration to
                                                  self-hosting possible
  -----------------------------------------------------------------------

These decisions should not be changed casually during implementation. If
a technical limitation requires a change, document the reason and assess
its effect on the PRD and other technical sections first.

------------------------------------------------------------------------

## 3. System architecture

### 3.1 High-level architecture

The system consists of four primary components:

1.  **Next.js application:** User interface, server-side business logic,
    authentication-aware operations, public application endpoints, and
    integration endpoints.
2.  **Supabase:** PostgreSQL database, authentication, private object
    storage, Row Level Security, and Realtime events.
3.  **n8n Cloud:** Background orchestration, CV retrieval and
    extraction, Gemini assessment, email delivery, Google Sheets
    synchronization, retries, and operational automation.
4.  **External providers:** Google Gemini, Gmail, and Google Sheets.

Vercel hosts the Next.js application. Supabase Cloud hosts the database,
authentication, and storage. n8n Cloud hosts automation workflows.

``` mermaid
flowchart TD
    Applicant[Candidate / Applicant] -->|HTTPS| Web[Next.js Application on Vercel]
    Staff[Admin / Recruiter] -->|HTTPS| Web
    Web -->|Auth, queries, mutations| SB[(Supabase)]
    Web -->|Signed upload URL| Storage[(Private Supabase Storage)]
    Applicant -->|Direct signed upload| Storage
    Staff -->|Authorized CV access| Storage
    Web -->|Create processing task| SB
    N8N[n8n Cloud] -->|Poll and atomically claim jobs| SB
    N8N -->|Retrieve CV securely| Storage
    N8N -->|Extract and assess| Gemini[Google Gemini]
    N8N -->|Persist results and statuses| SB
    N8N -->|Sync records| Sheets[Google Sheets]
    N8N -->|Send approved messages| Gmail[Gmail]
    SB -->|Realtime updates| Web
```

### 3.2 Component responsibilities

  -----------------------------------------------------------------------
  Component               Responsibilities        Must not own
  ----------------------- ----------------------- -----------------------
  Next.js client          Render pages, collect   Privileged secrets,
                          user input, show        direct unrestricted
                          loading/error/success   database access, AI
                          states, subscribe to    provider credentials
                          authorized Realtime     
                          changes                 

  Next.js server          Validate requests,      Long-running CV/AI jobs
                          check user permissions, that belong in n8n
                          execute trusted         
                          operations, issue       
                          signed URLs, create     
                          queue records, expose   
                          secure endpoints        

  Supabase Database       Canonical records,      AI processing or email
                          relationships, queue    delivery
                          state, audit history,   
                          integration state,      
                          authorization policies  

  Supabase Storage        Private original CV     Public hosting of
                          files and CV versions   candidate files

  n8n Cloud               Background job          Primary source of truth
                          orchestration,          for recruitment records
                          extraction, AI          
                          assessment, email,      
                          Sheets synchronization, 
                          retries                 

  Gemini                  Generate assessment     Final hiring decisions
                          output from supplied CV or direct database
                          and job evidence        access

  Google Sheets           Secondary operational   Authoritative
                          mirror for the existing candidate/application
                          Talent Pool and Human   records
                          Review tabs             

  Gmail                   Initial email delivery  Authoritative
                          provider                email-template or
                                                  application data store
  -----------------------------------------------------------------------

### 3.3 Application structure

Use the Next.js App Router with TypeScript.

The application should be organized by domain rather than placing all
business logic in large page or component files. Expected domains
include:

-   Authentication and user profiles.
-   Jobs and job publishing.
-   Public application submission.
-   Candidates and applications.
-   CV versions and file access.
-   AI assessments and reassessments.
-   Recruitment pipeline and status history.
-   Interviews.
-   Internal notes.
-   Notifications.
-   Email communications.
-   Google Sheets synchronization.
-   Activity and audit records.
-   Agency settings and integrations.
-   System health and recovery.

Shared validation schemas, permission checks, database access helpers,
and service functions should be reusable by Server Actions and Route
Handlers. Avoid duplicating business rules between the two.

### 3.4 Server Actions and Route Handlers

Use **Server Actions** for normal authenticated dashboard mutations
where a form/action-oriented interaction is appropriate. Examples:

-   Create or edit a job.
-   Change an application's recruitment status.
-   Assign or reassign an application.
-   Add an internal note.
-   Approve a prepared communication.
-   Update agency settings.

Use **Route Handlers** where an explicit HTTP endpoint is required.
Examples:

-   Public application submission.
-   Signed upload URL creation and upload confirmation.
-   n8n callbacks, if callbacks are used for a particular workflow.
-   Integration webhooks.
-   Health/status endpoints that require controlled access.
-   Any endpoint consumed by an external client or automation.

Both paths must call shared server-side domain services and validation.
A Server Action is not inherently secure merely because it runs on the
server; every operation must authenticate and authorize the actor.

### 3.5 System boundaries

-   The browser must not receive the Supabase service-role key, n8n API
    credentials, Gemini credentials, Gmail credentials, or other
    privileged secrets.
-   Supabase RLS remains an independent security boundary even when
    Next.js checks permissions.
-   n8n uses server-side credentials with the minimum permissions
    required for its tasks.
-   Google Sheets receives only the fields needed for its existing
    operational purpose. Original CV content and unnecessary personal
    data must not be copied.
-   AI output is advisory. Recruitment status and final decisions remain
    under human control.

------------------------------------------------------------------------

## 4. Core data flow

### 4.1 Public application flow

1.  An administrator creates a job and publishes it.
2.  The system generates a dedicated application URL associated with
    that job.
3.  A candidate opens the public form and provides the required details,
    consent, answers to configured questions, and a PDF or DOCX CV.
4.  The browser requests an upload authorization from a Next.js Route
    Handler.
5.  The server validates the request and returns a short-lived signed
    upload URL for a private Storage location.
6.  The browser uploads the file directly to Supabase Storage.
7.  The browser submits the application details and uploaded-file
    reference to the public application endpoint.
8.  The server validates the job, form version, consent, file reference,
    and submitted fields.
9.  The server resolves or creates the candidate profile and creates the
    application in a database transaction.
10. The database enforces duplicate protection for the same
    candidate/job combination.
11. A processing queue record is created. The application is saved even
    if n8n is unavailable.
12. n8n polls for pending work and atomically claims the job.
13. n8n retrieves the CV securely, extracts text, loads the applicable
    job description and criteria, and invokes Gemini.
14. n8n validates the structured response and saves a new immutable
    assessment record.
15. The appropriate Google Sheets synchronization task and any required
    email tasks are queued.
16. The dashboard receives database changes through Supabase Realtime or
    fetches the updated records normally.
17. The recruiter reviews the assessment and makes any human recruitment
    decision.

A candidate-facing success page and application-received email should
only be shown/sent after the application has been durably saved. The UI
must not claim that AI assessment is complete merely because the
application was submitted.

### 4.2 Manual candidate/application flow

1.  An authenticated recruiter opens the manual candidate-entry flow.
2.  The recruiter enters candidate details, selects a job, records the
    application source, and uploads a CV.
3.  The server validates the user, job, fields, file, and permission to
    create the application.
4.  The candidate profile is resolved or created; the application is
    created with source `Manual Entry` or the selected source.
5.  The CV is stored as a version linked to that application.
6.  The recruiter explicitly triggers AI assessment when ready.
7.  The same processing queue and n8n workflow used by public
    applications processes the application.
8.  Assessment, sync, and activity records are stored and shown in the
    dashboard.

Public and manual submissions must converge on the same underlying
application and assessment services. Do not create separate AI
assessment implementations for the two entry paths.

### 4.3 Reassessment flow

-   A recruiter with permission requests a reassessment.
-   A new processing task and assessment attempt are created.
-   The new assessment references the exact CV version, job description
    version, criteria version, thresholds, prompt version, and model
    used.
-   A new assessment record is created; prior assessments remain
    unchanged.
-   Reassessment must not automatically change the application's
    recruitment status.
-   The dashboard should support comparison of the current assessment
    with a previous assessment.

### 4.4 CV replacement flow

-   Only authorized agency staff can upload a replacement CV in the MVP.
-   The previous file version remains retained according to agency
    retention settings.
-   The new version becomes the current version for that application.
-   Any subsequent assessment references the new CV version.
-   Existing assessments continue referencing the exact CV version
    originally assessed.
-   Replacing a CV does not silently trigger reassessment unless the
    recruiter explicitly requests it.

### 4.5 Google Sheets synchronization flow

-   Supabase is updated first.
-   A separate synchronization task is queued.
-   n8n sends the mapped record to the appropriate existing sheet/tab.
-   Shortlist and Maybe results go to the existing Talent Pool tab.
-   Review for rejection and fallback/manual-review cases go to the
    existing Human Review tab.
-   The task records success/failure, attempts, timestamps, and error
    details.
-   Failed synchronization is retried and can be manually retried by an
    administrator.
-   A Sheets failure must never roll back or delete a candidate,
    application, or assessment in Supabase.

The exact column mapping must be verified against the existing workflow
and actual Google Sheets headers before implementation. Do not invent
new column names or change the current sheet structure without checking
it.

### 4.6 Email flow

-   The application creates an email task in Supabase.
-   n8n claims and processes the task.
-   n8n loads the correct agency-branded template and recipient/context.
-   Gmail is used as the initial sending provider.
-   The outcome and provider response are recorded.
-   Temporary failures follow the retry policy.
-   Rejection messages require recruiter review and approval before
    being queued for sending.
-   The system should distinguish queued, sending, sent/accepted by
    provider, failed, and approval-required states. Do not label a
    message "delivered" unless delivery confirmation is actually
    available.

------------------------------------------------------------------------

## 5. Frontend technical requirements

### 5.1 Technology

-   Next.js with App Router.
-   TypeScript.
-   Tailwind CSS.
-   shadcn/ui as a component foundation, not as a substitute for
    considered product design.
-   Supabase client libraries using appropriate browser and server
    clients.
-   Zod or an equivalent schema validator for shared input validation.
-   Supabase Realtime for relevant live updates.

Use stable, mutually compatible versions at project initialization and
record them in the package manifest and lockfile. Avoid unnecessary
dependencies.

### 5.2 UI design constraints

The UI should feel like a deliberately designed professional recruitment
SaaS product, not a generic AI-generated dashboard.

Design requirements:

-   Desktop-first with a responsive mobile experience.
-   Restrained palette based on the agency's configurable branding. XK's
    initial brand palette is `#d56a48`, `#091625`, and `#0e1a2b`; agency
    branding must be configurable per deployment.
-   Clear typography, hierarchy, spacing, and practical information
    density.
-   Purposeful layouts and consistent interaction patterns.
-   Avoid random gradients, excessive rounded cards, oversized headings,
    decorative icons, repetitive generic layouts, and excessive empty
    space.
-   Tables should be the primary pattern for application management.
-   Provide useful empty, loading, success, validation,
    permission-denied, and error states.
-   Maintain accessible contrast, keyboard interaction, labels, and
    focus states.

### 5.3 Navigation and role-aware pages

The planned navigation includes:

-   Overview.
-   Jobs.
-   Applications.
-   Candidates / Talent Pool.
-   Interviews.
-   Reports.
-   Notifications.
-   Settings (Admin only).

Only show sections that are implemented and enabled for the current
phase. Phase 2/3 features should not appear as fully functional in
Phase 1. If a preview is useful, clearly label it as unavailable or
forthcoming rather than exposing dead controls.

The overview should be role-aware and show relevant recruitment
activity. Admins see agency-wide information; recruiters see information
permitted by their role and access scope.

### 5.4 Application list and detail

The application list should support:

-   Candidate name and email.
-   Job.
-   AI score and recommendation.
-   Actual recruitment status.
-   Assigned recruiter, when assignments are enabled.
-   Source and submission date.
-   Search, sort, filters, and pagination.

The application detail view should organize:

-   Candidate profile information.
-   Application and job information.
-   CV file and version history.
-   Application answers.
-   AI assessment and assessment history.
-   Recruitment status and status history.
-   Internal notes when enabled.
-   Activity history.

AI score/recommendation and recruitment status must be displayed as
separate concepts.

### 5.5 Client-side data behaviour

-   Use normal server/data fetching for initial page load.
-   Subscribe to Supabase Realtime only for records and events relevant
    to the current user and visible screen.
-   Unsubscribe when a view is no longer active.
-   Treat Realtime as an update signal, not as the only source of truth.
    Fetch canonical data from Supabase after relevant events or
    reconnects.
-   Provide fallback refresh behaviour if Realtime disconnects.
-   Do not expose data in a client subscription unless the user is
    authorized to read it under RLS.

------------------------------------------------------------------------

## 6. Backend and API requirements

### 6.1 Validation

-   Validate all client-submitted data on the server.
-   Use shared schemas for request validation and structured AI output
    validation where possible.
-   Never trust client-supplied role, user ID, job ownership,
    application status, file path, assessment result, or permission
    claims.
-   Normalize email addresses before identity matching and duplicate
    checks.
-   Validate that a job is published and accepting applications before
    public submission.
-   Validate application form version and required custom answers.
-   Validate uploaded file ownership/reference and expected storage
    location before creating an application.

### 6.2 Public endpoints

The public application flow must expose only the minimum required
operations. Public endpoints must:

-   Accept submissions only for valid published jobs.
-   Enforce request validation and reasonable rate limits.
-   Prevent clients from selecting privileged fields or setting their
    own assessment/recruitment status.
-   Verify consent and the applicable privacy/policy version.
-   Avoid exposing candidate records or whether a particular email is
    already in the system beyond what is necessary to provide a safe
    user experience.
-   Use generic, safe error responses where detailed errors could expose
    personal information.

### 6.3 Authenticated operations

Every authenticated operation must:

1.  Establish the current authenticated user.
2.  Confirm that the account is active.
3.  Resolve the user's agency role and applicable permissions.
4.  Validate the requested operation and target record.
5.  Enforce record-level access in Supabase RLS.
6.  Write required activity/audit events.
7.  Return only the information needed by the caller.

### 6.4 n8n integration endpoints and credentials

-   n8n should use secure server-side credentials to access Supabase.
-   Credentials must be stored in n8n's credential manager or an
    equivalent secret store.
-   Do not put privileged secrets in workflow node literals, exported
    JSON, source control, browser code, or client-visible environment
    variables.
-   Any Next.js endpoint exposed to n8n must authenticate requests and
    validate payloads.
-   If the selected queue model uses polling and database RPC rather
    than callbacks, callbacks should not be added without a clear
    requirement.
-   n8n should use least-privilege access. Prefer narrowly scoped
    database functions or a dedicated integration role over unrestricted
    access where practical.
-   Rotate compromised or exposed credentials promptly.

------------------------------------------------------------------------

## 7. Database and persistence requirements

The detailed schema will be specified in the separate database design
deliverable. The following logical entities and relationships are
required.

### 7.1 Core logical entities

  -----------------------------------------------------------------------
  Entity                              Purpose
  ----------------------------------- -----------------------------------
  User profiles                       Agency staff identity, role, active
                                      state, and profile details

  Jobs                                Job details, publication state,
                                      owner/creator, and configuration

  Job description versions            Immutable or versioned snapshots
                                      used for historical assessments

  Job assessment criteria             Job-specific assessment dimensions
                                      and weighting/configuration

  Job application questions           Configurable application form
                                      questions and options

  Candidates                          Central candidate profile,
                                      independent of individual
                                      applications

  Applications                        Candidate's application to a
                                      specific job

  Application answers                 Candidate's answers to that job's
                                      configured questions

  CV versions                         Stored CV file references, version
                                      metadata, and extraction state

  Assessments                         Immutable AI assessment results and
                                      version snapshots

  Assessment criteria results         Per-criterion scores and supporting
                                      evidence

  Processing jobs                     Durable queue for CV extraction and
                                      AI assessment

  Application status history          History of human recruitment-stage
                                      changes

  Internal notes                      Staff-only notes associated with an
                                      application

  Interviews                          Interview schedule, participants,
                                      location/link, notes, and state

  Notifications                       In-dashboard user notifications

  Email tasks/logs                    Queued communications, approval
                                      state, attempts, and provider
                                      outcomes

  Integration sync tasks/logs         Google Sheets synchronization state
                                      and errors

  Activity/audit logs                 Important user and system actions

  Agency settings                     Branding, thresholds, templates,
                                      retention, and integration settings

  Consent/processing records          Candidate consent or manually
                                      declared processing basis,
                                      timestamp, and policy version
  -----------------------------------------------------------------------

### 7.2 Candidate and application model

-   One candidate profile can have multiple applications.
-   Each application belongs to exactly one job and one candidate.
-   A candidate can apply to different jobs.
-   The same candidate must not create a second application for the same
    job through repeated public submission.
-   Duplicate enforcement must exist at database level, not only in the
    UI.
-   Candidate email matching should use a normalized value (trimmed and
    case-normalized).
-   A unique normalized email per agency is a reasonable initial
    identity rule, subject to final schema design.
-   Admin merge must preserve linked applications, CV versions,
    assessments, and relevant history. Merge operations require
    confirmation and an auditable record.
-   Application source should distinguish Website, LinkedIn, Email, and
    Manual Entry at minimum.

### 7.3 Assessment immutability and provenance

An assessment is an immutable result record. Do not edit the original AI
score, recommendation, strengths, gaps, or criterion evidence after
saving.

Each assessment must retain:

-   Application ID.
-   CV version ID.
-   Job description version or snapshot.
-   Criteria version or snapshot.
-   Threshold values used.
-   AI provider and model identifier.
-   Prompt version identifier.
-   Structured assessment output.
-   Processing timestamp and duration where available.
-   Validation outcome and relevant processing metadata.
-   Any safe diagnostic reference needed to investigate a failure.

Recruiter overrides must be stored separately from AI output and include
the selected decision, reason, actor, and timestamp.

### 7.4 Historical snapshots

Changes to a job description, scoring criteria, or thresholds must not
rewrite past assessments. Every assessment must be reproducible in
context from the saved version metadata and input references, subject to
data-retention and deletion obligations.

### 7.5 Database constraints and indexes

The schema design must include appropriate:

-   Primary and foreign keys.
-   Unique constraints for duplicate application prevention.
-   Check constraints or validated enums for controlled statuses.
-   Indexes for common filters and joins.
-   Indexes for pending queue retrieval and retry scheduling.
-   Indexes for normalized candidate email, job, application status,
    score, source, recruiter assignment, and date fields where
    justified.
-   Referential behaviour that preserves history and prevents accidental
    cascading deletion of recruitment records.

Do not add indexes speculatively. Confirm them against expected query
patterns and test with representative data.

### 7.6 Database transactions

Operations that must succeed or fail together should use database
transactions or narrowly scoped database functions. Examples include:

-   Resolving/creating a candidate and creating an application.
-   Enforcing duplicate protection.
-   Claiming a processing task.
-   Saving an assessment and completing its processing task.
-   Merging candidate profiles.
-   Recording status changes and corresponding activity history.

------------------------------------------------------------------------

## 8. Authentication, authorization, and security

### 8.1 Authentication

Use Supabase Auth.

-   No public staff registration.
-   Admin invites agency users by email.
-   Invited users set up their credentials.
-   Support login, logout, and password reset.
-   Admin can deactivate/reactivate accounts.
-   Deactivated users must lose access to protected application
    operations.
-   Use secure session handling appropriate to the Next.js server/client
    architecture.
-   Protect all dashboard routes and server operations.

### 8.2 Roles and permissions

Two roles are required:

**Admin** - Agency-wide access. - Manage jobs, users, settings, and
integrations. - Review all candidates and applications. - Manage
deletion/retention approvals. - Recover failed processing and
synchronization tasks. - View agency-wide operational information.

**Recruiter** - View agency-wide candidates and applications, subject to
the agreed visibility rules. - Edit only applications assigned to them
unless an Admin grants additional permission. - Review assessments and
make permitted recruitment-stage changes. - Trigger reassessments where
authorized. - Access CVs only through authorized, temporary access.

The role/permission matrix must be encoded in shared authorization logic
and enforced by RLS. Hiding a control in the UI is not sufficient.

**Important Phase 1 dependency:** The PRD places advanced recruiter
assignment functionality in a later phase while also requiring
recruiters to edit only assigned applications. These requirements cannot
both be fully enforced in Phase 1 without an assignment mechanism. The
implementation plan must resolve this explicitly by either including a
minimal assignment capability in Phase 1 or formally changing the Phase
1 recruiter edit rule. Do not silently weaken RLS to work around this
conflict.

### 8.3 Supabase Row Level Security

-   Enable RLS on all tables exposed through Supabase APIs.
-   Deny access by default and add explicit policies.
-   Policies must enforce authentication, active-user status, role, and
    record-level permission.
-   Public users must not receive direct read access to
    candidate/application tables.
-   Public submission should use a narrowly scoped server-side path or
    database function, not broad anonymous table permissions.
-   Storage access policies must restrict CV objects to authorized
    agency staff and secure processing identities.
-   Test RLS using separate Admin, Recruiter, unauthenticated, and
    deactivated-user contexts.

### 8.4 File security

CV files must be stored in a private Supabase Storage bucket.

Required controls:

-   Allow PDF and DOCX only.
-   Enforce a configurable maximum file size.
-   Check file extension, MIME type, and file signature where practical;
    do not trust browser-supplied MIME alone.
-   Generate unpredictable storage object paths.
-   Use short-lived signed upload and download URLs.
-   Validate that the file belongs to the relevant application and
    agency deployment.
-   Do not expose public bucket URLs.
-   Record upload/replacement and relevant access events.
-   Prevent path traversal and arbitrary object-reference access.
-   Keep original files separate from extracted text and processing
    artifacts.
-   Avoid storing CV text in general application logs or Google Sheets.

Malware scanning or a dedicated file-scanning service should be
evaluated before production based on available services, cost, and risk.
Do not claim that file-signature validation alone guarantees a file is
safe.

### 8.5 Secrets and environment variables

-   Store secrets in Vercel environment variables, Supabase secret
    configuration, and n8n credentials as appropriate.
-   Never commit `.env` files containing secrets.
-   Include a safe `.env.example` with variable names and placeholder
    values only.
-   Use server-only environment variables for privileged keys.
-   Never prefix privileged secrets with `NEXT_PUBLIC_`.
-   Use separate credentials for Development, Demo, and Production.
-   Document credential rotation and incident response procedures.

### 8.6 Privacy and data minimization

-   Public application forms must display an accessible privacy notice
    and explicit consent checkbox for CV processing, including AI
    processing, as required by the approved product requirements.
-   Store consent timestamp and policy version.
-   For manually entered candidates, record the staff member who
    registered the candidate and the declared permission/lawful
    processing basis.
-   Limit data sent to Gemini to what is necessary for the job
    assessment.
-   The AI prompt must not assess or infer age, nationality, gender,
    photographs, or other protected characteristics.
-   Missing information in a CV must not be treated as proof that the
    candidate lacks a qualification.
-   Candidate deletion and retention workflows must account for database
    records, CV objects, Google Sheets, provider-side data, and backups
    as far as technically and contractually possible.
-   The system must not claim legal compliance merely because these
    controls exist. The agency must confirm its lawful basis, notices,
    retention rules, and applicable legal obligations.

### 8.7 Auditability

Record important actions including:

-   Job creation, update, publication, pause, closure, and archive.
-   User invitations, role/permission changes, and deactivation.
-   Candidate/application creation, merge, archive, and authorized
    deletion.
-   CV upload, replacement, and relevant access events.
-   Assessment trigger, completion, failure, and reassessment.
-   Recruitment status changes and AI overrides.
-   Interview creation and changes.
-   Email approval and sending.
-   Retention decisions and deletion approvals.
-   Manual retry or recovery actions.

Audit entries should capture actor/system identity, action, target
record, timestamp, and relevant non-sensitive metadata. Do not store
full CV contents, passwords, access tokens, or unnecessary personal data
in audit logs. Ordinary users must not be able to edit or delete audit
history.

------------------------------------------------------------------------

## 9. CV processing and document extraction

### 9.1 Supported formats

Phase 1 supports:

-   PDF.
-   DOCX.

Other formats must be rejected with a clear explanation unless
explicitly added in a later version.

### 9.2 Processing stages

1.  Verify application and CV version references.
2.  Retrieve the file from private Supabase Storage using secure n8n
    credentials or a short-lived authorized URL.
3.  Detect and validate the file type.
4.  Extract text using an appropriate n8n-supported node, library, or
    verified extraction service.
5.  Normalize extracted text without changing its substantive meaning.
6.  Check that the result contains usable text.
7.  Store extraction state and safe diagnostics.
8.  Pass usable text to the AI assessment workflow.

### 9.3 Extraction failures

If extraction fails or returns unusable text:

-   Preserve the original uploaded file.
-   Mark the CV version/application processing state as requiring manual
    review.
-   Record a safe error category and diagnostic reference.
-   Notify the appropriate recruiter.
-   Allow an authorized recruiter to upload a corrected CV or enter
    corrected extracted text where the product flow permits.
-   Do not send empty, corrupted, or clearly unusable text to Gemini.
-   Do not discard the application.

### 9.4 Extraction technology verification

The existing workflow accepts CV text from its application form and does
not currently demonstrate PDF/DOCX extraction or Supabase file
retrieval. Therefore, the exact extraction node/library is a technical
verification item, not an assumed existing capability.

During implementation planning, test representative PDFs and DOCX files,
including scanned/image-only PDFs, multi-column layouts, tables, and
unusually large documents. Scanned PDFs may require OCR; OCR support and
cost must be explicitly evaluated rather than assumed.

------------------------------------------------------------------------

## 10. AI assessment integration

### 10.1 Provider

Google Gemini remains the initial AI provider. The existing Gemini
workflow should be preserved and adapted.

The architecture should isolate provider-specific prompt and API details
behind a consistent assessment interface/workflow contract so another
provider can be introduced later without redesigning the dashboard.

No new paid OpenAI or Anthropic dependency is required for Phase 1.

### 10.2 Assessment inputs

The assessment should receive only relevant information:

-   Extracted CV text from the specified CV version.
-   Job description version.
-   Job-specific criteria and weighting/configuration.
-   Candidate application answers, where configured.
-   Assessment thresholds applicable to the job.
-   Prompt and schema version.

The AI must distinguish information stated in the CV from information
supplied in application answers. It must not invent qualifications or
infer missing facts.

### 10.3 Structured output

Gemini output must follow a versioned JSON schema. At minimum, the
logical output includes:

-   Overall score from 0 to 100.
-   Recommendation enum: `Shortlist`, `Maybe`, or
    `Review for rejection`.
-   Criterion-level scores.
-   Supporting evidence for criterion scores.
-   Strengths.
-   Gaps.
-   Missing information requiring verification.
-   Screening questions when the workflow branch requires them.

The exact schema, required fields, numeric bounds, allowed enums, and
string/array limits will be defined in the implementation contract.

### 10.4 Current scoring defaults

Initial default thresholds:

-   75--100: Shortlist.
-   45--74: Maybe.
-   Below 45: Review for rejection.

Thresholds are configurable per job. Every assessment stores the exact
thresholds used. A later threshold change must not alter historical
assessments.

### 10.5 Assessment safeguards

-   Use only job-relevant evidence.
-   Do not assess age, nationality, gender, photos, or protected
    characteristics.
-   Do not infer a missing qualification from silence.
-   Include evidence and uncertainty/missing-information indicators.
-   Keep the AI recommendation separate from recruitment status.
-   Never automatically reject, shortlist for interview, hire, or
    otherwise make a final recruitment decision solely from AI output.
-   A human recruiter remains responsible for reviewing the result and
    deciding the next recruitment action.

### 10.6 Validation and failure handling

-   Parse and validate the model response against the versioned schema.
-   Reject malformed, truncated, or incomplete output.
-   Apply limited retries for transient model/provider failures and
    invalid output where retrying is appropriate.
-   Avoid unbounded retry loops.
-   After retry exhaustion, set the assessment/processing state to
    `Needs Manual Review` or an equivalent explicit failure state.
-   Notify the appropriate recruiter and make the failure visible to an
    administrator.
-   Store safe diagnostic details, not secrets or unnecessary CV
    content.
-   Preserve failed attempts for troubleshooting without presenting them
    as completed assessments.

### 10.7 Assessment version snapshot

Each completed assessment must preserve:

-   AI provider.
-   Model identifier.
-   Prompt version.
-   Output schema version.
-   Job description version/snapshot.
-   Criteria version/snapshot.
-   Threshold values.
-   CV version assessed.
-   Application answers/version used, where relevant.
-   Assessment timestamp.
-   Structured output and validation state.

The original AI result is immutable. Human overrides are separate
records with reason, actor, and timestamp.

------------------------------------------------------------------------

## 11. Background processing and queue design

### 11.1 Queue types

At minimum, the system needs durable queues/tasks for:

-   CV extraction and AI assessment.
-   Google Sheets synchronization.
-   Email delivery.

These may share common queue infrastructure or use purpose-specific
tables, but each task type must have clear state transitions, retry
behaviour, and observability.

### 11.2 Processing states

Assessment processing should support states equivalent to:

-   `Pending`
-   `Processing`
-   `Completed`
-   `Failed`
-   `Needs Manual Review`
-   `Cancelled` where an explicit cancellation flow is supported

Email and Sheets tasks should have their own state models appropriate to
those operations. Do not reuse one ambiguous status field for unrelated
task types.

### 11.3 Atomic job claiming

n8n uses scheduled polling to discover pending work. Job claiming must
be atomic, preferably through a PostgreSQL function/RPC that:

-   Selects an eligible pending or retryable task.
-   Locks or atomically updates it so only one worker can claim it.
-   Sets processing state, claim token/worker identifier, and claim
    timestamp.
-   Returns the claimed task payload.
-   Prevents two concurrent n8n executions from claiming the same task.

A simple "select pending rows, then update them" sequence is not
sufficient because concurrent workers can select the same row.

### 11.4 Lease expiry and recovery

-   Claimed jobs should have a lease/timeout.
-   If a worker crashes and the lease expires, the job becomes eligible
    for recovery according to policy.
-   Recovery must not cause duplicate side effects.
-   Processing steps should be idempotent or use stable idempotency
    keys.
-   A task that has exhausted its retry limit must stop automatic
    retries and become visible for human recovery.

### 11.5 Retry policy

The implementation must define configurable retry limits and backoff.
Use increasing delays for transient failures rather than retrying
continuously.

Classify errors where practical:

-   Transient network/provider errors: retry.
-   Rate limits: retry after the provider's indicated delay where
    available.
-   Invalid file or unsupported format: do not repeatedly retry without
    correction.
-   Invalid AI schema: limited retry, then manual review.
-   Authentication/permission errors: alert an administrator; do not
    loop indefinitely.
-   Permanent missing-record or invalid-job errors: fail safely and log.

Exact retry counts and intervals should be configurable and documented
during implementation. Do not invent provider guarantees.

### 11.6 Idempotency and duplicate side effects

-   Every queue task has a stable unique identifier.
-   A repeated trigger for the same intended assessment must not create
    duplicate assessment work.
-   Reassessment is a deliberate new operation and therefore creates a
    new assessment request.
-   Sheets upserts/appends must use a stable external key where the
    existing sheet structure allows it; otherwise, the synchronization
    design must prevent repeated duplicate rows.
-   Email tasks must avoid duplicate sends after uncertain execution
    outcomes. Use stable task IDs and record provider response IDs where
    available. Exactly-once email delivery cannot be guaranteed across
    all provider/network failure scenarios; design for safe
    at-least-once processing and duplicate mitigation.
-   Queue completion and result persistence should be coordinated so a
    crash does not mark an incomplete operation as successful.

### 11.7 Queue observability

Expose task status, attempts, timestamps, error category, and last
outcome to authorized staff. Phase 1 needs enough visibility to diagnose
and retry essential processing failures. A comprehensive System Health
page can be delivered in a later phase.

------------------------------------------------------------------------

## 12. Google Sheets integration

### 12.1 Role of Sheets

Google Sheets remains a secondary synchronized destination for
continuity with the user's existing recruitment workflow. Supabase is
authoritative.

### 12.2 Existing workflow compatibility

The existing n8n workflow writes:

-   Shortlist and Maybe records to the Talent Pool sheet/tab.
-   Review for rejection and fallback records to the Human Review
    sheet/tab.

The current workflow maps fields such as candidate name, years of
experience, software, sector, score, strengths, gaps, recommendation,
email, and date added. It does not currently map the original CV text.

Before implementation:

-   Inspect the actual spreadsheet headers and tabs.
-   Verify exact field names and order.
-   Confirm the target spreadsheet and tab identifiers.
-   Confirm whether current append behaviour needs to become an upsert
    or deduplicated append.
-   Preserve compatibility unless the agency approves a change.

### 12.3 Sync state

Track at least:

-   Pending.
-   Processing.
-   Succeeded.
-   Failed.
-   Retry scheduled or equivalent.

Store attempt count, timestamps, last error category, and target
tab/reference. Keep the full error detail restricted to authorized
operational views.

### 12.4 Data minimization

Do not send original CV files, full extracted CV text, passwords,
tokens, or unrelated candidate profile fields to Sheets. Send only the
agreed operational columns.

------------------------------------------------------------------------

## 13. Email integration

### 13.1 Initial provider

Gmail via n8n is the initial email provider. Keep provider-specific
operations behind a replaceable workflow/service boundary so a future
switch to Resend or SMTP does not require changes throughout the
dashboard.

### 13.2 Email categories

The system may support:

-   Application received.
-   Screening questions.
-   Interview invitation, reschedule, and related updates.
-   Application outcome.
-   Recruiter/admin operational notifications.

Exact templates and enabled categories should be configurable per
agency.

### 13.3 Approval and safety

-   Rejection emails require recruiter review and explicit approval.
-   AI recommendation alone must never trigger a rejection email.
-   The message should be generated from an approved agency-branded
    template and be reviewable/editable before approval.
-   Record who approved and who initiated sending.
-   Do not send messages when required recipient/template data is
    missing.

### 13.4 Delivery status

Record queued, processing, sent/accepted by provider, failed, and
approval-required states as appropriate. Provider acceptance is not
proof that a recipient read or received the message. Use accurate status
wording in the UI.

### 13.5 Provider constraints

Before production, verify Gmail account type, sending limits,
authentication, OAuth/credential setup, and suitability for the agency's
expected volume. Do not assume unlimited or guaranteed sending capacity.

------------------------------------------------------------------------

## 14. Notifications and realtime updates

### 14.1 Realtime

Use Supabase Realtime to update relevant dashboard information when
records change.

Examples include:

-   Assessment status changes.
-   New applications.
-   Assignment changes.
-   Interview changes.
-   Notification read/unread state.

Realtime subscriptions must be scoped and protected by RLS. Do not
broadcast candidate data to unauthorized clients.

### 14.2 Initial and fallback loading

-   Fetch canonical records when the page loads.
-   Use Realtime as a change signal.
-   Refetch relevant data after reconnect or missed events.
-   Show connection state only where useful; do not make the application
    unusable when Realtime is temporarily unavailable.

### 14.3 Phase placement

Phase 1 requires basic operational email alerts and clear processing
states for important failures. A full in-dashboard notification centre
with read/unread tracking and broad event coverage is Phase 2 unless the
final implementation plan explicitly moves a minimal subset forward.

------------------------------------------------------------------------

## 15. Reliability, backups, and recovery

### 15.1 Reliability principles

-   An application must be durably saved before background processing is
    attempted.
-   External provider failure must not delete or corrupt canonical
    records.
-   Each asynchronous operation must have a visible state.
-   Failures must be retryable where safe.
-   Human recovery must be possible for exhausted or non-retryable
    failures.
-   Avoid silent failures.

### 15.2 Backups

Database backups and CV file backups are separate requirements.

Target approach:

-   Daily database backup or verified platform backup capability.
-   Daily CV file backup or continuous replication where practical.
-   Additional backup before major schema or deployment changes.
-   Documented backup retention.
-   Regular restore tests.
-   Restrict backup access and protect backup credentials.
-   Define recovery time and recovery point objectives with the agency
    before production.

Do not assume a Supabase database backup automatically includes Supabase
Storage objects. Verify the selected Supabase plan's database backup
capability and design a separate file-backup/replication process.

### 15.3 Recovery testing

Test restoration of:

-   Database records and relationships.
-   CV files and object references.
-   Environment configuration and required secrets.
-   n8n workflows and credentials (using secure export/recovery
    practices).
-   Google Sheets connection and synchronization continuity.

A backup that has never been restored is not a verified recovery plan.

### 15.4 Operational monitoring

Phase 1 must expose essential failure states for CV extraction,
assessment processing, and Sheets synchronization, and provide a safe
retry path for authorized admins.

A broader System Health page covering n8n executions, Gemini, Gmail,
Supabase connectivity, and recent operational errors is planned for a
later phase. Avoid exposing secrets or raw sensitive payloads in health
views.

------------------------------------------------------------------------

## 16. Deployment and environment configuration

### 16.1 Hosting baseline

  Component             Initial hosting
  --------------------- ---------------------------
  Next.js application   Vercel
  Database              Supabase Cloud
  Authentication        Supabase Auth
  CV storage            Supabase Cloud Storage
  Automation            n8n Cloud
  AI                    Google Gemini
  Email                 Gmail through n8n
  Spreadsheet sync      Google Sheets through n8n

The agency should use its own domain or subdomain for its deployment,
subject to deployment and ownership arrangements.

### 16.2 Environment isolation

Maintain three independent environments:

**Development** - Used for local development and feature testing. -
Separate Supabase project and storage. - Separate n8n
workflow/configuration and credentials. - Synthetic or appropriately
anonymized test data only.

**Demo** - Used for sales demonstrations. - Separate Supabase project,
storage, and n8n configuration. - Realistic synthetic jobs, candidates,
CV examples, assessments, statuses, and metrics. - Never populate with
real candidate data.

**Production** - Used by one real agency. - Agency-specific Supabase
project, storage, credentials, n8n configuration, and domain. - Real
candidate data. - Restricted access and production backup/recovery
procedures.

Do not use a single database with a simple `demo=true` flag as a
substitute for isolation.

### 16.3 Per-agency deployment model

-   One agency per deployment.
-   No shared multi-tenant database in the initial product.
-   Each agency gets independent production data and integrations.
-   Xander Kreativ maintains a reusable master codebase and
    deployment/configuration process.
-   Branding, thresholds, templates, job settings, and integration
    settings must be configurable rather than hardcoded.
-   Client ownership/access to accounts and infrastructure should be
    agreed contractually before handoff.

### 16.4 Configuration

Use environment variables for deployment-specific settings and
database-backed agency settings for editable business configuration.

Examples of environment-level configuration:

-   Supabase URL and public/anon key.
-   Server-only Supabase service credentials where required.
-   n8n webhook/base configuration and authentication secrets.
-   Public application base URL.
-   Environment identifier.

Examples of agency-level configuration:

-   Agency name, logo, brand colours, contact details.
-   Default assessment thresholds.
-   Email templates and sender configuration references.
-   Retention policy settings.
-   Enabled features.
-   Application form defaults.

Never store secrets in ordinary agency settings visible to browser
users.

### 16.5 CI/CD and release discipline

-   Use Git for source control.
-   Keep dependency lockfiles committed.
-   Use separate deployment environment variables.
-   Run linting, type checks, tests, and build checks before production
    deployment.
-   Apply database migrations in a controlled order.
-   Back up before risky production migrations.
-   Test in Development and Demo before Production.
-   Keep deployment and rollback instructions.
-   Do not edit production workflow logic without versioning and a
    recovery path.

### 16.6 n8n Cloud considerations

n8n Cloud is the initial hosting choice for the first production pilot.
Before launch, verify:

-   Plan execution limits and pricing.
-   Whether the polling interval and expected workload are supported.
-   Concurrent execution limits.
-   Workflow retention and execution-log settings.
-   Credential and workflow export/recovery options.
-   Available backup and restore capabilities.
-   Any plan-specific restrictions that affect the queue design.

Keep the integration portable so a later move to self-hosted n8n does
not require a Next.js or database redesign.

------------------------------------------------------------------------

## 17. Performance and scalability

### 17.1 Initial capacity target

Design for approximately 1,000 applications per month, multiple jobs,
and multiple recruiters.

This is a planning target, not a claim of tested capacity. Validate
performance with representative data and realistic usage before
production.

### 17.2 Performance principles

-   Paginate application and candidate lists at the database level.
-   Filter and sort in queries rather than downloading entire datasets
    to the browser.
-   Add indexes based on common filters and query plans.
-   Keep CV files out of ordinary database rows.
-   Process extraction and AI work asynchronously.
-   Limit Realtime subscriptions to relevant records.
-   Avoid loading full candidate histories for every table row.
-   Use server-side access checks and avoid unnecessary round trips.
-   Monitor storage growth, database usage, n8n executions, and provider
    limits.

### 17.3 Growth path

The initial architecture should support increased volume through
query/index improvements, queue tuning, and service-plan upgrades before
introducing a separate backend or distributed infrastructure. Do not
prematurely add microservices, message brokers, or a multi-tenant
platform.

------------------------------------------------------------------------

## 18. Testing requirements

### 18.1 Testing layers

-   Unit tests for validation, permission helpers, status transitions,
    scoring thresholds, and mapping logic.
-   Integration tests for Supabase operations, database functions, queue
    claiming, and storage access.
-   API tests for public submissions and protected Route Handlers.
-   RLS tests for each role and unauthenticated access.
-   End-to-end tests for public and manual application journeys.
-   Workflow tests for n8n extraction, Gemini output validation, Gmail,
    and Sheets synchronization.
-   Recovery tests for provider outages, retries, duplicate triggers,
    and worker crashes.

### 18.2 Phase 1 public application acceptance test

The Phase 1 release must demonstrate the complete journey:

1.  Admin creates and publishes a job.
2.  System generates the dedicated application link.
3.  Candidate opens the form and submits required details, consent,
    configured answers, and a PDF/DOCX CV.
4.  Duplicate submission for the same candidate/job is prevented.
5.  CV is securely uploaded and stored.
6.  n8n retrieves the correct CV and extracts usable text.
7.  n8n obtains the correct job description, criteria, thresholds, and
    form answers.
8.  Gemini returns structured output that passes schema validation.
9.  Assessment is stored in Supabase with version provenance.
10. Application and assessment appear in the dashboard.
11. The correct Google Sheets tab is synchronized.
12. Recruiter reviews the result and updates the actual recruitment
    status.
13. Status history and required activity records are saved.

Failure cases must also be tested: invalid file, extraction failure,
malformed AI response, n8n outage, Sheets outage, repeated submission,
expired signed URL, and unauthorized access.

### 18.3 Phase 1 manual-entry acceptance test

1.  Authorized recruiter creates or identifies a candidate profile.
2.  Recruiter selects a job and records the source.
3.  Recruiter uploads a PDF/DOCX CV.
4.  Duplicate application protection is enforced.
5.  Recruiter explicitly triggers assessment.
6.  The same n8n assessment path is used.
7.  Correct job description and criteria are applied.
8.  Results are saved and displayed.
9.  Google Sheets is synchronized.
10. Activity history records the important actions.
11. Reassessment creates a new immutable assessment.
12. Previous assessments remain available and unchanged.

### 18.4 Security acceptance tests

-   Anonymous user cannot read candidate or application records.
-   Anonymous user can only use the intended public submission flow.
-   Recruiter cannot perform Admin-only operations.
-   Recruiter cannot edit an unassigned application where assignment
    restrictions apply.
-   Deactivated users cannot access protected data or operations.
-   A user cannot retrieve another candidate's CV by changing an object
    path or ID.
-   Signed URLs expire as configured.
-   Privileged credentials are absent from browser bundles and Git.
-   RLS protects tables independently of frontend controls.
-   Public submission cannot set AI score, recommendation, recruitment
    status, or privileged ownership fields.

### 18.5 Reliability acceptance tests

-   Application is retained when n8n is unavailable.
-   A pending queue task is processed after service recovery.
-   Concurrent workers cannot claim the same task.
-   An expired claim can be recovered.
-   Retries stop at the configured limit.
-   Manual retry is auditable.
-   Duplicate webhook/queue triggers do not create duplicate
    assessments.
-   Sheets failure does not affect the canonical record.
-   Email failure is visible and safely retryable.
-   A worker crash does not falsely mark incomplete work as successful.

------------------------------------------------------------------------

## 19. Phased technical delivery

### Phase 1 --- Production-ready pilot

Build the minimum complete system for one real agency:

-   Next.js application foundation and responsive professional UI.
-   Supabase Auth and Admin/Recruiter roles.
-   Supabase database and RLS foundations.
-   Jobs, publishing, and dedicated application links.
-   Public application form with consent and configurable job questions.
-   PDF/DOCX upload to private Storage.
-   Candidate profiles and applications.
-   Duplicate prevention.
-   Manual candidate registration.
-   CV version management.
-   n8n queue, secure claiming, extraction, and existing Gemini
    assessment integration.
-   Structured AI result validation and immutable assessment history.
-   Recruitment pipeline and human overrides.
-   Existing Google Sheets synchronization with retry handling.
-   Essential email notifications and approved communication flow
    required by the Phase 1 journey.
-   Basic activity history, failure visibility, and manual recovery.
-   Foundational backups, security, and production deployment.
-   Isolated Development, Demo, and Production environments.

**Phase 1 release standard:** A real agency must be able to use the
complete public and manual application journeys safely. This is not a
static prototype.

### Phase 2 --- Operational expansion

-   Interview scheduling and candidate interview communications.
-   Rich internal notes.
-   Full recruiter assignment and workload management.
-   In-dashboard notification centre.
-   Expanded email templates and communication history.
-   Analytics and reports.
-   CSV/XLSX exports.
-   Broader pipeline conversion and source reporting.

**Dependency to resolve:** If the Phase 1 role model requires
assigned-only editing, a minimal assignment mechanism must be
implemented in Phase 1 even if advanced assignment management remains in
Phase 2.

### Phase 3 --- Advanced operations

-   Expanded System Health and integration monitoring.
-   Advanced audit/reporting views.
-   Retention review and admin-approved deletion workflows.
-   More complete backup/recovery automation and verification.
-   Additional integrations and provider options.
-   Further operational improvements based on pilot usage.

Security, RLS, consent, reliable processing, basic auditability, and
foundational backups are not deferred to later phases.

------------------------------------------------------------------------

## 20. Technical risks and verification register

The following items must be verified during implementation rather than
assumed.

  --------------------------------------------------------------------------
  Item                    Why it matters          Required action
  ----------------------- ----------------------- --------------------------
  PDF/DOCX extraction     Existing workflow       Test available n8n
  method                  currently receives CV   nodes/libraries/services
                          text rather than        against representative
                          uploaded files          documents

  Scanned PDF/OCR         Text extraction may     Decide whether OCR is in
                          fail on image-only      scope for pilot and assess
                          documents               cost/quality

  n8n Cloud plan          Polling, execution,     Verify selected plan
                          concurrency, and        against expected workload
                          retention limits may    
                          vary                    

  Supabase Storage backup Database backups may    Define and test separate
                          not include file        CV file backup/restore
                          objects                 

  Gmail sending limits    Agency email volume and Verify account type,
                          provider policies may   sending limits, and
                          affect reliability      authentication

  Google Sheets mapping   Existing spreadsheet    Inspect actual spreadsheet
                          headers and IDs are     and confirm exact mapping
                          external dependencies   

  Duplicate identity      Candidates may use      Finalize normalized email
                          different email         and admin merge rules in
                          addresses or have       schema design
                          inconsistent details    

  Recruiter assignment    Phase 1 permissions     Resolve the Phase 1
  timing                  depend on assignments,  minimum assignment
                          while advanced          requirement before
                          assignment was planned  implementing RLS
                          later                   

  Candidate deletion      Data may exist in       Define agency
                          backups and external    retention/deletion policy
                          providers               and document provider
                                                  limitations

  AI fairness and         AI assessments can be   Use job-related criteria,
  reliability             incomplete or biased    evidence, human review,
                                                  and periodic quality
                                                  review
  --------------------------------------------------------------------------

------------------------------------------------------------------------

## 21. Implementation standards for Codex

Codex should follow these standards when implementing the system:

1.  Treat this TRD and the approved PRD as the source of truth.
2.  Do not begin by generating the entire application in one pass.
    Implement in small, reviewable phases.
3.  Before coding a phase, inspect the existing repository and the
    supplied n8n workflow export.
4.  Preserve working Gemini scoring and screening-question logic unless
    a documented requirement requires a change.
5.  Do not assume the existing workflow already supports Supabase, file
    upload, or PDF/DOCX extraction; the supplied workflow currently does
    not demonstrate those capabilities.
6.  Create shared validation, authorization, and domain-service layers.
7.  Keep secrets out of source control and client bundles.
8.  Implement RLS alongside the relevant tables and test it before
    relying on frontend permissions.
9.  Use database migrations for schema changes. Do not make undocumented
    manual production changes.
10. Implement queue claiming atomically and test concurrent workers.
11. Make asynchronous tasks idempotent and recoverable.
12. Keep AI results immutable and human decisions separate.
13. Include loading, empty, success, validation, permission, and failure
    states.
14. Avoid unnecessary packages, abstractions, microservices, and
    infrastructure.
15. Do not introduce new paid AI providers in Phase 1.
16. Keep Development, Demo, and Production credentials and data
    separate.
17. Add tests for each important business rule and failure path.
18. Update technical documentation when implementation decisions change.
19. Do not silently resolve contradictions between the PRD and TRD.
    Raise them with a proposed minimal solution.
20. Keep the interface purposeful and professionally designed; do not
    rely on generic AI-generated dashboard patterns.

### 21.1 Definition of done for each implementation task

A task is not complete merely because the happy path works. It should
include:

-   Correct implementation of the stated requirement.
-   Server-side validation and authorization where applicable.
-   RLS or storage policy coverage where applicable.
-   Error and loading states.
-   Relevant tests.
-   No exposed secrets or sensitive debug output.
-   Updated documentation where behaviour or configuration changed.
-   Successful lint, type check, and build checks for the affected
    application.

------------------------------------------------------------------------

## 22. Next technical deliverables

After approval of this TRD, prepare the following in order:

1.  **System architecture and database schema:** ERD, tables, columns,
    types, constraints, indexes, RLS policy plan, storage layout, and
    migrations.
2.  **Detailed implementation plan:** phased tasks, dependencies,
    acceptance criteria, and Codex-ready instructions.
3.  **Existing n8n workflow adaptation plan:** node-by-node changes for
    queue polling, atomic claim, file retrieval, PDF/DOCX extraction,
    Gemini schema validation, Supabase persistence, Sheets sync, and
    email queue processing.
4.  **Deployment and operations checklist:** environment setup,
    credentials, backup/restore, monitoring, and production handoff.

The database schema and n8n adaptation plan should be based on
inspection of the actual existing workflow and verified provider
capabilities, not assumptions.

------------------------------------------------------------------------

**End of TRD v1.0**
