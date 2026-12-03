# XK Recruiter Dashboard

## Product Requirements Document (PRD)

**Product:** XK Recruiter Dashboard\
**Product Owner:** Xander Kreativ\
**Document Type:** Product Requirements Document\
**Version:** 1.0\
**Status:** Initial Product Specification\
**Date:** 1 December 2026

------------------------------------------------------------------------

# 1. Product Overview

## 1.1 Product Vision

XK Recruiter Dashboard is a configurable recruitment management
application designed to help recruitment agencies manage candidates, job
applications, CV screening, AI-assisted assessments and recruitment
workflows from one central platform.

The system will combine a web-based recruitment dashboard with an
existing n8n AI-assisted CV screening workflow.

It will allow recruitment agencies to:

-   Create and manage job vacancies.
-   Receive applications through dedicated job application links.
-   Register candidates manually.
-   Store and manage candidate CVs.
-   Automatically assess applications using AI.
-   Review AI-generated recommendations and supporting evidence.
-   Manage recruitment stages and candidate progress.
-   Coordinate recruitment activities.
-   Monitor recruitment performance.

The product will be developed as a reusable master application by Xander
Kreativ. Each agency deployment will operate independently, with its own
database, storage, automation configuration, users and branding.

## 1.2 Product Objectives

The primary objectives are to:

1.  Reduce manual administrative work in recruitment.
2.  Make candidate information easier to organise and retrieve.
3.  Accelerate initial CV screening using AI assistance.
4.  Give recruiters a structured way to review AI assessments.
5.  Provide visibility into recruitment pipelines.
6.  Maintain a reliable history of candidate applications and
    recruitment decisions.
7.  Provide a reusable recruitment solution that Xander Kreativ can
    deploy for multiple agencies.

## 1.3 Target Users

**Primary users:** - Recruitment agency administrators. - Recruitment
consultants and recruiters.

**Secondary users:** - Job applicants interacting with public
application forms.

Candidates will not have dashboard accounts in Phase 1.

## 1.4 Product Deployment Model

The product will follow a single-agency-per-deployment model.

Each agency receives an independent deployment containing:

-   Its own Next.js application.
-   Its own Supabase project.
-   Its own database and file storage.
-   Its own n8n workflow configuration.
-   Its own agency users.
-   Its own branding and email configuration.
-   Its own production data.

Xander Kreativ maintains the reusable master codebase and uses it to
create and configure independent client deployments.

This is not a shared multi-tenant SaaS platform in the initial release.

------------------------------------------------------------------------

# 2. Technology Direction

The following technologies have already been selected.

  Component                    Technology
  ---------------------------- --------------------------
  Frontend                     Next.js
  Language                     TypeScript
  Styling                      Tailwind CSS
  UI components                shadcn/ui
  Database                     Supabase PostgreSQL
  Authentication               Supabase Auth
  File storage                 Supabase Storage
  Automation                   n8n
  AI provider                  Google Gemini
  Initial email provider       Gmail
  Secondary data destination   Google Sheets
  Frontend hosting             Vercel
  Database hosting             Supabase Cloud
  Automation hosting           n8n Cloud or self-hosted

Supabase will be the primary system of record.

Google Sheets will remain synchronised with relevant recruitment records
but will not control the application's data.

The existing working n8n workflow will be extended rather than
unnecessarily rebuilt.

------------------------------------------------------------------------

# 3. User Roles and Permissions

The application will have two primary roles.

## 3.1 Administrator

Administrators have agency-wide access.

They can:

-   View all candidates and applications.
-   Create, edit, publish, pause, close and archive jobs.
-   Manage job descriptions and AI assessment criteria.
-   Manage users and invitations.
-   Assign and reassign applications.
-   Review and manage all AI assessments.
-   Override AI recommendations with documented reasons.
-   Manage recruitment stages.
-   Manage candidate profiles.
-   Merge duplicate candidate profiles.
-   Manage application and CV records.
-   View agency-wide reports.
-   Manage application and email settings.
-   Manage retention and deletion approvals.
-   View system health information.

## 3.2 Recruiter

Recruiters can:

-   View agency candidates and applications.
-   View candidate profiles and AI assessments.
-   Register candidates manually.
-   Trigger AI assessments for manual applications.
-   Update applications assigned to them.
-   Add internal notes to applications.
-   Update recruitment stages for assigned applications.
-   Review CVs and application answers.
-   View relevant activity history.

Recruiters can see unassigned applications in read-only mode but cannot
edit them unless additional access is granted.

Administrators can edit all applications and reassign work.

## 3.3 Permission Enforcement

Permissions must be enforced at the backend and database levels.

Supabase Row Level Security (RLS) must protect agency records and
restrict unauthorised actions.

Hiding interface elements is not sufficient security.

## 3.4 Authentication

The system will use invitation-only authentication.

Required functionality:

-   Login.
-   Logout.
-   Password creation through invitation.
-   Password reset.
-   User invitation by administrators.
-   User activation and deactivation.

Public recruiter registration will not be available.

------------------------------------------------------------------------

# 4. Functional Requirements

## 4.1 Dashboard Overview

**Priority: Phase 1**

After login, users will land on a role-aware overview dashboard.

The overview should display:

-   Total active applications.
-   New applications requiring attention.
-   Assessments pending.
-   Assessments completed.
-   Applications requiring human review.
-   Shortlisted candidates.
-   Upcoming interviews.
-   Recent recruitment activity.

Administrators see agency-wide statistics.

Recruiters see statistics according to their access permissions.

The dashboard should prioritise actionable information rather than
decorative charts.

## 4.2 Job Management

**Priority: Phase 1**

Administrators can create and manage job vacancies.

Each job should support:

-   Job title.
-   Job description.
-   Location.
-   Employment type.
-   Required skills.
-   Required experience.
-   Preferred qualifications.
-   Assessment criteria.
-   AI scoring thresholds.
-   Custom application questions.
-   Recruiter assignments.
-   Application link.

### Job Statuses

  Status      Description
  ----------- ------------------------------------
  Draft       Job is not publicly accessible
  Published   Applications are accepted
  Paused      Temporarily stops applications
  Closed      No longer accepts applications
  Archived    Removed from active job management

Closing or pausing a job must not delete existing applications.

### Dedicated Application Links

Each published job receives its own application link.

The link automatically identifies the relevant job and associates the
resulting application with its job ID.

A public careers listing page is excluded from Phase 1.

## 4.3 Application Form Management

**Priority: Phase 1**

Each job has its own application form.

The form will collect:

-   Full name.
-   Email address.
-   Phone number, depending on job configuration.
-   CV document.
-   Required consent.
-   Job-specific application questions.

### Configurable Phone Number

Administrators can configure phone number requirements per job:

-   Required.
-   Optional.
-   Hidden.

### Custom Application Questions

Administrators can add job-specific questions.

Initial supported field types:

-   Short text.
-   Long text.
-   Dropdown.
-   Yes/No.

Each question supports:

-   Question wording.
-   Required or optional setting.
-   Dropdown options where applicable.
-   Display order.

Answers are stored against the relevant application.

The form architecture should allow future field types without requiring
a complete redesign.

### Candidate Consent

Public applicants must explicitly consent to the processing of their CV,
including AI-assisted processing, for the application.

The system must record:

-   Consent status.
-   Consent timestamp.
-   Privacy policy version.

The privacy notice must be accessible from the application form.

## 4.4 Candidate Application Confirmation

**Priority: Phase 1**

After successful submission:

1.  Display an on-screen confirmation.
2.  Send an automatic confirmation email.
3.  Include the job title and acknowledgement of receipt.

The email must use the agency's branding.

The system must not promise an interview or response timeline unless
configured by the agency.

## 4.5 Candidate Management

**Priority: Phase 1**

The system must maintain a central candidate profile.

A candidate may apply for multiple jobs.

The relationship will be:

-   One candidate profile.
-   Multiple independent applications.
-   Separate assessments and recruitment histories for each application.

### Candidate Profile Fields

**Core fields:** - Full name. - Email. - Phone number.

**Optional fields:** - Location. - LinkedIn URL. - Portfolio URL. -
Professional summary.

Additional profile fields should be optional.

### Duplicate Candidate Prevention

The application must prevent duplicate submissions for the same email
and job.

The uniqueness rule is:

`Email + Job ID = One application`

The same email can apply for different jobs.

Database-level constraints must enforce duplicate prevention.

### Duplicate Profile Merging

Administrators can merge duplicate candidate profiles after reviewing
and confirming the operation.

Merging must preserve:

-   Applications.
-   CV versions.
-   Assessment history.
-   Activity history.
-   Related records.

The operation must be logged.

## 4.6 CV Management

**Priority: Phase 1**

Supported file formats:

-   PDF.
-   DOCX.

The system must:

-   Validate file type.
-   Enforce configurable file-size limits.
-   Store original CV files securely.
-   Extract text for AI assessment.
-   Preserve the original file for recruiter access.
-   Allow authorised users to preview or download CVs.

### CV Version History

Recruiters can upload replacement CVs for an existing application.

The system must preserve previous versions and identify the latest
version.

Every AI assessment must reference the specific CV version used.

Candidates cannot update CVs themselves in Phase 1.

### Extraction Failure

If CV extraction fails:

-   Preserve the original document.
-   Mark the processing state as requiring manual review.
-   Notify the appropriate recruiter.
-   Allow a corrected CV or manually entered extracted text.
-   Prevent empty or unusable CV content from being sent for AI
    assessment.

## 4.7 Manual Candidate Registration

**Priority: Phase 1**

Recruiters can create candidate profiles and applications manually.

This supports candidates received through:

-   LinkedIn.
-   Email.
-   Direct referrals.
-   Other recruitment channels.

Required information includes:

-   Candidate name.
-   Email.
-   Selected job.
-   CV document.
-   Application source.

Application source options initially include:

-   Website.
-   LinkedIn.
-   Email.
-   Manual Entry.

Manual applications use the same assessment workflow as public
applications.

Recruiters can trigger the AI assessment when the application is ready.

The system must record the recruiter who registered the candidate and
the declared consent or other appropriate processing basis.

## 4.8 AI-Assisted CV Assessment

**Priority: Phase 1**

The existing n8n workflow will be extended to work with Supabase and
job-specific assessment information.

Google Gemini remains the initial AI provider.

The existing scoring approach will be retained as the starting point:

  Score      Initial Recommendation
  ---------- ------------------------
  75--100    Shortlist
  45--74     Maybe
  Below 45   Review for rejection

Administrators can configure thresholds per job.

The threshold configuration used for an assessment must be preserved in
its assessment record.

Changing thresholds later must not rewrite historical assessments.

### Assessment Inputs

The AI receives:

-   CV extracted text.
-   Job description.
-   Job-specific assessment criteria.
-   Candidate answers to custom application questions.

The AI must distinguish between information found in the CV and
information supplied through application answers.

It must:

-   Use only supplied candidate information.
-   Avoid inventing experience or qualifications.
-   Identify missing information without treating it automatically as
    proof of absence.
-   Avoid using protected personal characteristics such as age, gender
    or nationality as assessment criteria.
-   Provide evidence supporting its findings.
-   Leave final recruitment decisions to human recruiters.

### Assessment Outputs

Each assessment should contain:

-   Overall score.
-   Recommendation.
-   Individual criterion scores.
-   Supporting evidence.
-   Strengths.
-   Gaps.
-   Missing information requiring verification.
-   Screening questions where applicable.
-   Assessment timestamp.
-   Job description version.
-   CV version used.
-   Threshold configuration used.
-   Processing status.

### Immutable Assessments

AI-generated assessments must remain unchanged after creation.

Recruiters cannot edit the original AI score, strengths, gaps or
recommendation.

Recruiters can separately:

-   Override the recommendation.
-   Record a reason for overriding it.
-   Add internal notes.
-   Trigger a new assessment.

The original AI assessment and human decision must remain
distinguishable.

### Assessment History

Every reassessment creates a new assessment record.

The system must retain previous assessments.

Recruiters should be able to compare assessments side by side.

Reassessment must not automatically change the recruitment status.

### AI Failure Handling

If assessment fails:

1.  Attempt a limited number of automatic retries.
2.  Record the failure.
3.  Mark the assessment as requiring manual review if retries fail.
4.  Notify the appropriate recruiter.
5.  Allow authorised users to retry or proceed with manual review.

## 4.9 Recruitment Pipeline Management

**Priority: Phase 1**

AI recommendations and recruitment statuses must be separate.

Initial recruitment statuses:

-   New.
-   Screening.
-   Shortlisted.
-   Interview Scheduled.
-   Interviewed.
-   Hired.
-   Rejected.
-   On Hold.

Recruiters can update recruitment statuses for applications they are
authorised to manage.

Administrators can update any application.

The system must record status changes, including actor and timestamp.

AI recommendations must never automatically determine final recruitment
outcomes.

## 4.10 Google Sheets Synchronisation

**Priority: Phase 1**

The existing Google Sheets workflow will be retained.

Two destinations remain:

**Talent Pool** - Shortlisted applications. - Maybe applications.

**Human Review** - Review for rejection. - Manual-review fallback cases.

Supabase remains the primary source of truth.

Google Sheets synchronisation must:

-   Run through n8n.
-   Record sync status.
-   Support retries.
-   Record sync failures.
-   Avoid losing candidate records when Sheets is unavailable.

A Sheets failure must never prevent the primary Supabase record from
being saved.

## 4.11 Email Communication

**Priority: Phase 1 foundations; expanded templates in Phase 2**

Gmail will remain the initial email provider through n8n.

Email functionality will include:

-   Application confirmation.
-   Screening questions.
-   Interview-related communications.
-   Application outcome communications.

Agency-branded reusable templates should be supported.

Sensitive rejection emails require recruiter review and approval before
sending.

Email delivery attempts and failures must be recorded.

The provider architecture should allow future replacement with another
email service.

## 4.12 Internal Notes

**Priority: Phase 2**

Recruiters can add internal notes to applications.

Each note must record:

-   Content.
-   Author.
-   Timestamp.
-   Related application.

Notes are visible only to authorised agency staff.

## 4.13 Recruiter Assignment

**Priority: Phase 2**

Administrators can assign and reassign applications to recruiters.

Assignments belong to applications rather than candidate profiles.

Recruiters can filter applications by assignment.

## 4.14 Interview Management

**Priority: Phase 2**

The system will support interview scheduling.

Interview fields include:

-   Date and time.
-   Online or in-person.
-   Meeting link or location.
-   Interviewer.
-   Notes.
-   Interview status.

Initial interview statuses:

-   Scheduled.
-   Completed.
-   Cancelled.
-   Rescheduled.

Configured email notifications will be sent to relevant recruiters and
candidates.

Calendar integration is not included in the initial scope.

## 4.15 Notification Centre

**Priority: Phase 2**

An in-dashboard notification centre will support:

-   New applications.
-   Completed assessments.
-   Manual review requests.
-   Recruiter assignments.
-   Interview updates.
-   CV processing failures.
-   Google Sheets synchronisation failures.

Notifications should include:

-   Read/unread state.
-   Timestamp.
-   Relevant record.
-   Actionable destination.

## 4.16 Reporting and Analytics

**Priority: Phase 2**

The system should support:

-   Total candidates and applications.
-   Applications per job.
-   Shortlisted applications.
-   Rejected applications.
-   Hired candidates.
-   Pending assessments.
-   AI recommendation distribution.
-   Recruiter workload.
-   Application sources.
-   Recruitment pipeline conversion.

Filters should include:

-   Date.
-   Job.
-   Recruiter.
-   Source.

AI recommendations and actual recruitment outcomes must be reported
separately.

## 4.17 Search and Filtering

**Priority: Phase 1 foundations**

Recruiters should be able to search and filter applications using:

-   Candidate name.
-   Email.
-   Job.
-   Skills and software.
-   Industry or sector.
-   AI score.
-   AI recommendation.
-   Recruitment status.
-   Assigned recruiter.
-   Application source.
-   Date.

Search should support combined filters and pagination.

## 4.18 Archive Management

**Priority: Phase 2**

Authorised users can archive candidates and applications without
permanently deleting them.

The system must:

-   Preserve recruitment history.
-   Allow restoration.
-   Support active and archived filters.
-   Archive applications independently.

Archiving one application must not archive a candidate's other
applications.

------------------------------------------------------------------------

# 5. User Experience and Interface Requirements

## 5.1 Visual Direction

The interface must look like a professionally designed recruitment SaaS
product.

It must not resemble a generic AI-generated dashboard template.

### Brand Direction

Primary colours:

  Colour         Hex
  -------------- -----------
  Coral accent   `#d56a48`
  Dark navy      `#091625`
  Deep navy      `#0e1a2b`
  White          `#ffffff`

Supporting neutral colours may be introduced for backgrounds, borders
and text.

### Design Principles

-   Purposeful layouts.
-   Strong information hierarchy.
-   Restrained use of colour.
-   Practical information density.
-   Consistent spacing and typography.
-   Clear, predictable interactions.
-   Useful empty, loading and error states.
-   Minimal decorative elements.
-   Accessible contrast and readable text.

Avoid:

-   Unnecessary gradients.
-   Excessive rounded cards.
-   Oversized headings.
-   Decorative icons everywhere.
-   Repetitive layouts.
-   Excessive empty space.
-   Unnecessary animations.

## 5.2 Dashboard Navigation

The dashboard will use a persistent left-hand sidebar.

Initial navigation:

1.  Overview.
2.  Jobs.
3.  Applications.
4.  Candidates / Talent Pool.
5.  Interviews.
6.  Reports.
7.  Notifications.
8.  Settings --- Administrator only.

Navigation items must respect user permissions.

A profile menu will provide account details and logout.

## 5.3 Applications Table

The Applications section will use a table-first layout.

Columns:

-   Candidate name and email.
-   Job title.
-   AI score.
-   AI recommendation.
-   Recruitment status.
-   Assigned recruiter.
-   Application date.
-   Actions.

Required table functionality:

-   Search.
-   Sorting.
-   Filtering.
-   Pagination.
-   Quick actions.

A Kanban pipeline view is deferred.

## 5.4 Application Details Page

Each application will have a dedicated details page.

Sections:

1.  Candidate information.
2.  CV preview and download.
3.  AI assessment.
4.  Application question responses.
5.  Recruitment pipeline.
6.  Internal notes.
7.  Activity history.

This page serves as the primary workspace for reviewing an application.

## 5.5 Mobile Responsiveness

The product will be desktop-first with a responsive mobile experience.

Mobile users must be able to:

-   View applications.
-   View candidate profiles.
-   Review assessment results.
-   Update recruitment statuses.
-   Manage notifications.
-   Perform essential recruiter actions.

Complex administrative workflows may remain optimised for desktop.

------------------------------------------------------------------------

# 6. Security, Privacy and Compliance

Security and privacy are foundational requirements, not optional later
enhancements.

## 6.1 Data Protection

The system must:

-   Restrict access to authenticated agency users.
-   Enforce role-based access.
-   Apply Supabase RLS policies.
-   Protect private CV files.
-   Use secure file access mechanisms.
-   Protect API credentials and secrets.
-   Avoid exposing privileged Supabase keys in the frontend.
-   Validate incoming application data.
-   Validate uploaded documents.
-   Protect automation endpoints.

## 6.2 AI Data Processing

Candidate information sent to Gemini must be handled securely.

The system should minimise unnecessary personal information sent to AI
services.

The agency must be informed about relevant external processing and
data-handling arrangements.

## 6.3 Auditability

Important operations must be recorded.

Examples:

-   Job creation and updates.
-   Candidate registration.
-   CV uploads.
-   Assessment triggers and completion.
-   Recruitment status changes.
-   Human overrides.
-   Interview changes.
-   Email approval and sending.
-   User and permission changes.
-   Profile merging.
-   Deletion approvals.

Audit records should identify the actor, action, affected record and
timestamp.

Ordinary users must not be able to modify or delete protected audit
history.

## 6.4 Candidate Deletion Requests

The product must support candidate data deletion requests.

Administrators control the review and approval process.

When authorised:

-   Remove relevant personal data.
-   Remove associated CV files.
-   Handle related application records.
-   Handle Google Sheets records.
-   Preserve an appropriate audit record without unnecessarily retaining
    personal information.

The system must recognise that external AI providers, email systems and
backups may have separate retention limitations.

## 6.5 Data Retention

Administrators can configure candidate data retention periods.

The system will identify records due for review and notify
administrators.

Records must not be automatically deleted solely because a retention
period has expired.

An administrator must approve or decline deletion.

------------------------------------------------------------------------

# 7. Reliability and System Operations

## 7.1 Processing Reliability

The system must track:

-   CV upload status.
-   CV extraction status.
-   AI assessment status.
-   Email delivery status.
-   Google Sheets synchronisation status.

Failures must be recorded and recoverable where possible.

## 7.2 System Health

A system health interface will eventually provide visibility into:

-   n8n execution failures.
-   AI assessment processing.
-   CV extraction.
-   Gmail delivery.
-   Google Sheets synchronisation.
-   Supabase connectivity.

It should display recent errors, processing states, last synchronisation
and available recovery actions.

Advanced monitoring will be delivered in a later phase, while essential
failure tracking and recovery are required in Phase 1.

## 7.3 Backups and Recovery

The system must support database and CV file backups.

Initial backup direction:

-   Daily database backups.
-   Daily CV file backups or continuous replication where practical.
-   Additional backups before major changes.
-   Defined backup retention.
-   Regular restoration tests.

Database backups and file backups must be treated separately.

------------------------------------------------------------------------

# 8. Performance and Scalability

The initial design target is approximately 1,000 applications per month.

The system should support multiple jobs and recruiters within a single
agency deployment.

The architecture should allow growth beyond this target without
requiring a complete rebuild.

Avoid premature infrastructure complexity.

Prioritise:

-   Efficient database queries.
-   Appropriate indexes.
-   Pagination.
-   Secure file handling.
-   Reliable asynchronous automation.
-   Controlled AI processing.

------------------------------------------------------------------------

# 9. Phased Product Scope

The product will be developed incrementally.

## Phase 1 --- Production-Ready Agency Pilot

**Objective:** Deliver a functional recruitment management system that
can be deployed to one real recruitment agency.

Included:

-   Authentication and role-based access.
-   Admin and Recruiter roles.
-   Dashboard overview.
-   Job creation and management.
-   Dedicated application links.
-   Configurable application forms.
-   Candidate registration.
-   Central candidate profiles.
-   Candidate/application relationships.
-   Duplicate application prevention.
-   PDF and DOCX CV uploads.
-   Secure CV storage.
-   CV text extraction.
-   Existing n8n workflow integration.
-   Gemini AI assessments.
-   Job-specific assessment criteria.
-   Custom application answers included in AI assessment.
-   Immutable assessment history.
-   Assessment comparison.
-   Manual candidate registration and assessment.
-   Recruitment status management.
-   Human recommendation overrides.
-   Search and filtering.
-   Basic activity logging.
-   Candidate consent records.
-   Application confirmation emails.
-   Existing Google Sheets synchronisation.
-   Essential failure handling and recovery.
-   Foundational security and backup arrangements.

Phase 1 must be suitable for a controlled real-agency pilot, not merely
a visual demonstration.

## Phase 2 --- Recruitment Operations

**Objective:** Improve daily recruiter coordination and agency
reporting.

Included:

-   Interview scheduling.
-   Internal notes.
-   Recruiter assignments.
-   In-dashboard notifications.
-   Expanded candidate communications.
-   Approved rejection email workflow.
-   Analytics and reporting.
-   CSV and XLSX exports.
-   Archive and restore functionality.
-   Expanded activity history.

## Phase 3 --- Advanced Administration and Operations

**Objective:** Improve long-term maintainability, governance and
extensibility.

Included:

-   Advanced system health monitoring.
-   Detailed audit and reporting capabilities.
-   Retention review and deletion approval workflows.
-   Advanced backup and recovery procedures.
-   Additional integrations.
-   Further operational improvements.

Public careers pages, candidate self-service portals, calendar
integrations and advanced recruitment workflow customisation are not
part of Phase 1.

------------------------------------------------------------------------

# 10. Phase 1 Acceptance Criteria

Phase 1 is not considered complete simply because the dashboard looks
good.

It must pass end-to-end functional tests.

## 10.1 Public Application Journey

The following must work:

1.  Administrator creates a job.
2.  Administrator publishes the job.
3.  System generates a dedicated application link.
4.  Candidate opens the link.
5.  Candidate completes the application form.
6.  Candidate uploads a valid PDF or DOCX CV.
7.  Candidate answers any required custom questions.
8.  Candidate provides required consent.
9.  System validates the application.
10. Duplicate submissions for the same email and job are prevented.
11. Candidate profile and application are saved in Supabase.
12. CV is stored securely.
13. CV text is extracted.
14. n8n retrieves the correct job description and assessment criteria.
15. Gemini processes the application.
16. Assessment results are saved in Supabase.
17. Recruiter can view the application and assessment.
18. Relevant Google Sheets record is synchronised.
19. Candidate receives an application confirmation.
20. Recruiter can update the recruitment status.

Failure scenarios must also be tested.

## 10.2 Manual Registration Journey

The following must work:

1.  Recruiter registers a candidate.
2.  Recruiter selects an existing job.
3.  Recruiter selects the application source.
4.  Recruiter uploads a CV.
5.  System creates or identifies the candidate profile.
6.  System creates the application.
7.  Recruiter triggers AI assessment.
8.  n8n retrieves the correct job specification.
9.  Gemini assesses the application.
10. Results are stored in Supabase.
11. Results appear in the dashboard.
12. Relevant Sheets records are synchronised.
13. Activity history records important actions.

Reassessment and duplicate prevention must also be tested.

## 10.3 Security and Permission Tests

Testing must confirm that:

-   Unauthenticated users cannot access private dashboard records.
-   Recruiters cannot perform administrator-only actions.
-   Recruiters cannot edit unassigned applications without permission.
-   CV files cannot be accessed by unauthorised users.
-   Privileged credentials are not exposed in frontend code.
-   Candidate consent records are preserved.
-   Deactivated users cannot continue accessing the application.

## 10.4 Failure and Recovery Tests

Testing must cover:

-   Invalid CV uploads.
-   CV extraction failures.
-   Gemini assessment failures.
-   n8n execution failures.
-   Gmail delivery failures.
-   Google Sheets synchronisation failures.
-   Duplicate applications.
-   Network interruptions.
-   Failed reassessment attempts.

The system must preserve primary Supabase records when secondary
integrations fail.

------------------------------------------------------------------------

# 11. Demo Environment

The reusable master project will include a separate demo environment.

It should contain realistic synthetic:

-   Jobs.
-   Candidate profiles.
-   Applications.
-   CV examples.
-   AI assessments.
-   Recruitment statuses.
-   Dashboard statistics.

The demo environment must be isolated from production data.

It must never expose real candidate information.

Each client production deployment must start with its own clean database
and storage.

The demo environment will be used by Xander Kreativ to demonstrate the
product to prospective recruitment agencies.

------------------------------------------------------------------------

# 12. Branding and White-Label Configuration

Each agency deployment should support configurable:

-   Agency name.
-   Logo.
-   Brand colours.
-   Dashboard identity.
-   Public application page branding.
-   Email branding.
-   Agency contact information.
-   Client domain or subdomain.

Branding must be configurable rather than hardcoded into the master
application.

Xander Kreativ retains the reusable master codebase.

------------------------------------------------------------------------

# 13. Commercial and Maintenance Model

The product will support a commercial model in which Xander Kreativ
deploys the system for individual recruitment agencies.

Post-deployment maintenance and support will be offered separately.

Potential maintenance services include:

-   Workflow monitoring.
-   Security updates.
-   Dependency updates.
-   Backup verification.
-   Bug fixes.
-   Minor improvements.
-   Technical support.
-   Periodic system health reviews.

The maintenance agreement should clearly define included work and
boundaries.

------------------------------------------------------------------------

# 14. Product Success Criteria

The product should be evaluated using practical outcomes.

Key success indicators include:

1.  An agency can create and publish jobs without technical assistance.
2.  Candidates can successfully submit applications.
3.  Recruiters can register candidates manually.
4.  Duplicate applications are prevented.
5.  AI assessments are completed and stored reliably.
6.  Recruiters can review AI evidence and make independent decisions.
7.  Candidate and application histories remain organised.
8.  Google Sheets continues receiving the expected records.
9.  Processing failures are visible and recoverable.
10. Recruiters can manage their recruitment pipeline from one dashboard.
11. The product can be independently deployed for another agency using
    the reusable master codebase.

------------------------------------------------------------------------

# 15. Important Product Principles

The following principles should guide all future product and technical
decisions.

1.  **Supabase is the source of truth.** Google Sheets is secondary.
2.  **AI assists; humans decide.** No automatic hiring or rejection
    decisions.
3.  **Candidate and application are separate entities.** One candidate
    can have multiple applications.
4.  **Historical assessments are immutable.** Reassessments create new
    records.
5.  **Permissions are enforced server-side.** Frontend restrictions
    alone are insufficient.
6.  **Failures must be visible and recoverable.** Silent data loss is
    unacceptable.
7.  **Security is foundational.** It cannot be postponed until the final
    phase.
8.  **Build for one agency deployment at a time.** Avoid premature
    multi-tenancy.
9.  **Keep the master codebase reusable.** Agency-specific configuration
    should not require rewriting the application.
10. **Prioritise working recruitment workflows over decorative
    features.**

------------------------------------------------------------------------

# 16. Next Documentation Deliverables

Following approval of this PRD, the next documents will be:

**Document 2 --- Technical Requirements Document (TRD)**

Defines the technical behaviour, integrations, APIs, authentication,
processing flows, security controls and operational requirements.

**Document 3 --- System Architecture and Database Design**

Defines component relationships, data flows, Supabase tables,
relationships, constraints, indexes, storage structure and access
policies.

**Document 4 --- Implementation Roadmap**

Defines development phases, dependencies, milestones, testing procedures
and individual Codex-ready implementation tasks.

------------------------------------------------------------------------

**End of PRD v1.0**
