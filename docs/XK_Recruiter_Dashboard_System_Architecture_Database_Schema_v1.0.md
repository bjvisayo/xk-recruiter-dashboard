# XK Recruiter Dashboard

## System Architecture & Database Schema

**Version:** 1.0\
**Date:** 2 December 2026\
**Status:** Architecture baseline for implementation\
**Related documents:** XK Recruiter Dashboard PRD v1.0 and TRD v1.0

------------------------------------------------------------------------

## 1. Purpose and guiding decisions

This document converts the approved product and technical decisions into
an implementation-oriented architecture and database design. It
supplements the PRD and TRD; it does not replace them.

The project is a production-ready pilot for one recruitment agency.
Xander Kreativ maintains a reusable master codebase, while each client
deployment has independent infrastructure, credentials and data.

### Core principles

-   **Supabase is the system of record.** Google Sheets is a secondary
    synchronized destination.
-   **Next.js + TypeScript** provides the dashboard, public application
    pages and server-side application logic.
-   **n8n** orchestrates CV extraction, Gemini assessment, email and
    Google Sheets integrations.
-   Preserve and adapt the existing working Gemini workflow; do not
    rebuild it without a demonstrated need.
-   Candidate profiles and job applications are separate entities.
-   One candidate can have multiple applications, but only one
    application per candidate per job.
-   AI assessment and human recruitment decisions remain separate.
-   Completed assessments and published job versions are immutable
    historical records.
-   Access control, privacy, auditability and reliable processing are
    foundational.
-   Build in phases. Do not implement every future feature in Phase 1.

------------------------------------------------------------------------

## 2. System architecture

### 2.1 High-level architecture

``` mermaid
flowchart TB
  subgraph People
    Admin[Admin]
    Recruiter[Recruiter]
    Candidate[Candidate]
  end

  subgraph Vercel["Vercel - Next.js application"]
    Dashboard[Authenticated dashboard]
    PublicForm[Public job application page]
    Server[Server Actions and Route Handlers]
    Session[Supabase Auth session and server authorization]
  end

  subgraph Supabase["Supabase Cloud - source of truth"]
    DB[(PostgreSQL)]
    Storage[(Private CV Storage)]
    RLS[Row Level Security]
    Queue[Durable processing and sync queues]
    Realtime[Realtime updates]
  end

  subgraph N8N["n8n automation"]
    Claim[Scheduled queue worker]
    Extract[PDF and DOCX extraction]
    Gemini[Gemini assessment]
    Gmail[Gmail email provider]
    Sheets[Google Sheets sync]
  end

  Admin --> Dashboard
  Recruiter --> Dashboard
  Candidate --> PublicForm
  Dashboard --> Server
  PublicForm --> Server
  Server --> Session
  Server --> DB
  Server --> Storage
  DB --> RLS
  DB --> Queue
  DB --> Realtime
  Claim --> Queue
  Claim --> Extract
  Extract --> Gemini
  Gemini --> DB
  Claim --> Gmail
  Claim --> Sheets
  Realtime --> Dashboard
```

### 2.2 Component responsibilities

  -----------------------------------------------------------------------
  Component               Responsibilities        Restrictions
  ----------------------- ----------------------- -----------------------
  Next.js dashboard       Staff interface,        Never expose privileged
                          job/application         keys in browser code
                          operations, server-side 
                          authorization           

  Public application      Validate job, form      No public access to
  routes                  answers, consent,       candidate records or
                          duplicate submissions   CVs
                          and upload              
                          authorization           

  Supabase Auth           Invitation-only staff   No public recruiter
                          authentication,         self-registration
                          sessions, password      
                          reset                   

  Supabase PostgreSQL     Canonical records,      Not dependent on Google
                          constraints, status     Sheets
                          history, queues and     
                          audit data              

  Supabase Storage        Private original CV     No public CV bucket or
                          files                   permanent public URLs

  n8n                     Background processing,  Not the authoritative
                          CV extraction, Gemini,  business database
                          email and Sheets        

  Gemini                  AI-assisted assessment  Never makes final
                                                  recruitment decisions

  Gmail                   Initial email provider  Provider should be
                          through n8n             replaceable

  Google Sheets           Secondary synchronized  Never treated as source
                          destination             of truth
  -----------------------------------------------------------------------

### 2.3 Request and processing patterns

**Synchronous operations** - Use Next.js Server Actions for
authenticated dashboard mutations where appropriate. - Use Route
Handlers for public submissions, upload authorization, secure webhooks
and integration callbacks. - Every server operation validates session,
role, ownership, input and record state. - Client-side visibility
controls are usability features, not security controls.

**Asynchronous operations** 1. Validate the job is published and the
submission is valid. 2. Create or match the candidate profile. 3. Create
the application, answers, consent record and CV metadata. 4. Create
assessment/processing and integration sync tasks. 5. Return a
confirmation without waiting for AI or Google Sheets. 6. n8n claims
queued work and processes it. 7. Results and status are written to
Supabase. 8. The dashboard updates through Supabase Realtime where
useful, with normal refetch as fallback.

Supabase is the durable queue and system of record. n8n execution
history is operational evidence, not a substitute for business records.

### 2.4 Environment isolation

Maintain separate Development, Demo and Production environments. Each
agency deployment must have its own: - Vercel project and environment
variables. - Supabase project, database and Storage. - n8n instance or
isolated environment and credentials. - Gemini, Gmail and Google Sheets
connections. - Agency branding, settings and application configuration.

Demo data must be synthetic. Never copy real candidate CVs or personal
information into Demo.

------------------------------------------------------------------------

## 3. Domain model and ERD

The most important modelling rule is:

**Candidate ≠ Application.**

A candidate is a person's central profile. An application is that
person's submission for one particular job. Every application has its
own CV versions, assessments, answers, recruitment status and assigned
recruiter.

``` mermaid
erDiagram
  PROFILES ||--o{ JOBS : creates
  PROFILES ||--o{ APPLICATIONS : assigned_to
  JOBS ||--o{ JOB_VERSIONS : has
  JOBS ||--o{ APPLICATIONS : receives
  CANDIDATES ||--o{ APPLICATIONS : submits
  JOB_VERSIONS ||--o{ JOB_CRITERIA : defines
  JOB_VERSIONS ||--o{ JOB_QUESTIONS : defines
  APPLICATIONS ||--o{ APPLICATION_ANSWERS : contains
  APPLICATIONS ||--o{ CV_VERSIONS : has
  APPLICATIONS ||--o{ ASSESSMENTS : receives
  APPLICATIONS ||--o{ ASSESSMENT_OVERRIDES : has
  APPLICATIONS ||--o{ APPLICATION_STATUS_HISTORY : records
  APPLICATIONS ||--o{ ASSIGNMENT_HISTORY : records
  APPLICATIONS ||--o{ PROCESSING_JOBS : queues
  APPLICATIONS ||--o{ INTEGRATION_SYNC_TASKS : syncs
  CANDIDATES ||--o{ CONSENT_RECORDS : has
  PROFILES ||--o{ ACTIVITY_LOGS : performs
```

The ERD is conceptual. The detailed table definitions below are the
implementation reference.

------------------------------------------------------------------------

## 4. Database conventions

-   Use `snake_case` table and column names.
-   Use UUID primary keys generated by PostgreSQL.
-   Use `timestamptz` and store timestamps in UTC.
-   Use `created_at` and `updated_at` on mutable business records.
-   Use deliberate foreign-key delete behaviour. Prefer `RESTRICT` or
    `SET NULL` over cascading deletion for recruitment history.
-   Enforce business invariants in PostgreSQL, not only in frontend
    validation.
-   Normalize email by trimming whitespace and lowercasing before
    matching.
-   Use typed columns for searchable business fields. Use `jsonb` only
    for variable settings or structured provider/model payloads.

### 4.1 Agency isolation

One agency per deployment means cross-agency isolation is provided by
separate Supabase projects, not by a shared multi-tenant schema. An
`agency_settings` singleton stores deployment branding and defaults.

Do not assume this schema is automatically safe for a future shared
multi-tenant SaaS. That would require a separate tenant-isolation design
and security review.

### 4.2 Human-readable references

Internal identity uses UUIDs. Human-readable references are separate: -
Job: `JOB-YYYY-NNNNNN` - Application: `APP-YYYY-NNNNNN`

Generate references with a database-side sequence/counter function. Do
not count rows in application code. Enforce uniqueness. References
remain unchanged after title edits.

------------------------------------------------------------------------

## 5. Phase 1 database schema

### 5.1 `profiles`

One record per authenticated staff member, linked to `auth.users`.

  Column         Type            Rules
  -------------- --------------- ------------------------------
  `id`           `uuid`          PK; equals `auth.users.id`
  `full_name`    `text`          Required
  `email`        `text`          Required staff contact email
  `role`         `text`          Check: `admin`, `recruiter`
  `is_active`    `boolean`       Default true
  `created_at`   `timestamptz`   Default now
  `updated_at`   `timestamptz`   Trigger maintained

Only Admins can invite staff and assign roles. A user must never be able
to promote themselves. Deactivated staff lose access immediately.

### 5.2 `agency_settings`

One configuration row per deployed agency.

  Column                        Type            Rules
  ----------------------------- --------------- ------------------------------
  `id`                          `uuid`          PK
  `agency_name`                 `text`          Required
  `logo_path`                   `text`          Optional branding asset path
  `primary_color`               `text`          Validated hex colour
  `accent_color`                `text`          Validated hex colour
  `contact_email`               `text`          Required
  `contact_phone`               `text`          Optional
  `website_url`                 `text`          Optional
  `timezone`                    `text`          IANA timezone
  `default_cv_max_bytes`        `bigint`        Default 10 MB
  `default_ai_provider`         `text`          `gemini` initially
  `created_at` / `updated_at`   `timestamptz`   Standard timestamps

Never store API keys, OAuth refresh tokens or provider secrets here.
Keep secrets in n8n credentials or managed environment secrets.

### 5.3 `jobs`

Represents a vacancy independently of changing description versions.

  ------------------------------------------------------------------------
  Column                   Type                    Rules
  ------------------------ ----------------------- -----------------------
  `id`                     `uuid`                  PK

  `job_ref`                `text`                  Unique generated job
                                                   reference

  `title`                  `text`                  Required

  `department`             `text`                  Optional

  `location`               `text`                  Optional

  `employment_type`        `text`                  Optional

  `status`                 `text`                  `draft`, `published`,
                                                   `paused`, `closed`,
                                                   `archived`

  `default_recruiter_id`   `uuid`                  FK → profiles, nullable

  `created_by`             `uuid`                  FK → profiles

  `published_at`           `timestamptz`           Nullable

  `closed_at`              `timestamptz`           Nullable

  `created_at` /           `timestamptz`           Standard timestamps
  `updated_at`                                     
  ------------------------------------------------------------------------

Only Admins create, edit, publish, pause, close and archive jobs in
Phase 1. Public submissions are accepted only while
`status = 'published'`. Paused, closed and archived jobs retain existing
applications. Changing the default recruiter affects future applications
only.

### 5.4 `job_versions`

Immutable snapshots of published job description and assessment
configuration.

  Column                      Type             Rules
  --------------------------- ---------------- -----------------------------
  `id`                        `uuid`           PK
  `job_id`                    `uuid`           FK → jobs
  `version_number`            `integer`        Unique per job, starts at 1
  `description`               `text`           Required snapshot
  `responsibilities`          `text`           Optional
  `requirements`              `text`           Required snapshot
  `assessment_instructions`   `text`           Optional
  `threshold_shortlist_min`   `numeric(5,2)`   Default 75
  `threshold_maybe_min`       `numeric(5,2)`   Default 45
  `published_by`              `uuid`           FK → profiles
  `published_at`              `timestamptz`    Required
  `change_summary`            `text`           Optional

Published versions are immutable. Assessment-affecting changes create a
new version; minor administrative edits do not. Assessments always store
the exact version used. New versions do not automatically reassess
existing applications.

### 5.5 `job_criteria`

Criteria belonging to a specific job version.

  Column             Type             Rules
  ------------------ ---------------- ---------------------------
  `id`               `uuid`           PK
  `job_version_id`   `uuid`           FK → job_versions
  `criterion_key`    `text`           Stable key within version
  `label`            `text`           e.g. Technical skills
  `description`      `text`           Evaluation definition
  `weight`           `numeric(6,3)`   Non-negative
  `sort_order`       `integer`        Display order
  `is_required`      `boolean`        Default false

Validate total weights when publishing a version. Published criteria are
immutable.

### 5.6 `job_questions`

Custom application questions defined per job version.

  -----------------------------------------------------------------------
  Column                  Type                    Rules
  ----------------------- ----------------------- -----------------------
  `id`                    `uuid`                  PK

  `job_version_id`        `uuid`                  FK → job_versions

  `question_key`          `text`                  Stable key within
                                                  version

  `question_text`         `text`                  Required

  `question_type`         `text`                  `short_text`,
                                                  `long_text`,
                                                  `dropdown`, `yes_no`

  `options`               `jsonb`                 Dropdown options where
                                                  relevant

  `is_required`           `boolean`               Default false

  `sort_order`            `integer`               Display order
  -----------------------------------------------------------------------

Questions are versioned with the job so historic answers remain
interpretable against the form the candidate actually saw.

### 5.7 `candidates`

One central profile per person, initially matched by normalized email.

  Column                        Type            Rules
  ----------------------------- --------------- ---------------------
  `id`                          `uuid`          PK
  `first_name`                  `text`          Required
  `last_name`                   `text`          Required
  `email`                       `text`          Required
  `normalized_email`            `text`          Required, unique
  `phone`                       `text`          Optional
  `location`                    `text`          Optional
  `linkedin_url`                `text`          Optional
  `portfolio_url`               `text`          Optional
  `professional_summary`        `text`          Optional
  `is_archived`                 `boolean`       Default false
  `merged_into_candidate_id`    `uuid`          Self-FK, nullable
  `created_at` / `updated_at`   `timestamptz`   Standard timestamps

Rules: - Normalize email server-side and enforce unique
`normalized_email` in PostgreSQL. - Match emails case-insensitively
after trimming. - A different email is not automatically assumed to be a
different person. - Admins can merge duplicate profiles with explicit
conflict resolution. - A merge moves related applications to the primary
profile, preserves their history and archives the duplicate profile. -
Updating an email to one already in use must be blocked and sent for
Admin review.

### 5.8 `applications`

One candidate's application to one job.

  --------------------------------------------------------------------------
  Column                     Type                    Rules
  -------------------------- ----------------------- -----------------------
  `id`                       `uuid`                  PK

  `application_ref`          `text`                  Unique generated
                                                     application reference

  `candidate_id`             `uuid`                  FK → candidates

  `job_id`                   `uuid`                  FK → jobs

  `applied_job_version_id`   `uuid`                  FK → job_versions

  `assigned_recruiter_id`    `uuid`                  FK → profiles, nullable

  `source`                   `text`                  `website`, `linkedin`,
                                                     `email`,
                                                     `manual_entry`, `other`

  `source_details`           `text`                  Optional

  `status`                   `text`                  Recruitment stage

  `is_archived`              `boolean`               Default false

  `withdrawal_reason`        `text`                  Nullable

  `withdrawn_at`             `timestamptz`           Nullable

  `created_by`               `uuid`                  Nullable for public
                                                     submission; staff FK
                                                     for manual entry

  `created_at` /             `timestamptz`           Standard timestamps
  `updated_at`                                       
  --------------------------------------------------------------------------

Recruitment statuses: - `new` - `screening` - `shortlisted` -
`interview_scheduled` - `interviewed` - `hired` - `rejected` -
`on_hold` - `withdrawn`

Rules: - Unique `(candidate_id, job_id)` prevents repeat applications to
the same job. - The same candidate may apply to different jobs. - Public
duplicate submissions return a clear already-applied response and do not
create another application. - New applications inherit the job's current
default recruiter, if configured; otherwise they remain unassigned. -
One primary recruiter owns an application at a time. - Admins
assign/reassign. Recruiters view all agency applications but edit only
assigned applications. - AI recommendation is not a recruitment
status. - Applications can be archived independently of other
applications belonging to the same candidate. - Status changes must be
recorded in `application_status_history`.

### 5.9 `cv_versions`

CV history belongs to an application, not the shared candidate profile.

  ------------------------------------------------------------------------
  Column                  Type                    Rules
  ----------------------- ----------------------- ------------------------
  `id`                    `uuid`                  PK

  `application_id`        `uuid`                  FK → applications

  `version_number`        `integer`               Unique per application

  `storage_path`          `text`                  Private Storage object
                                                  path

  `original_filename`     `text`                  Sanitized display
                                                  filename

  `mime_type`             `text`                  PDF or DOCX allowlist

  `file_size_bytes`       `bigint`                \> 0 and \<= configured
                                                  limit

  `sha256_hash`           `text`                  Optional integrity aid

  `is_current`            `boolean`               One current version per
                                                  application

  `extraction_status`     `text`                  `pending`, `processing`,
                                                  `completed`,
                                                  `needs_manual_review`,
                                                  `failed`

  `extracted_text`        `text`                  Restricted access

  `extraction_error`      `text`                  Sanitized error

  `uploaded_by`           `uuid`                  Nullable for public
                                                  submission

  `created_at`            `timestamptz`           Default now
  ------------------------------------------------------------------------

Rules: - PDF and DOCX only in Phase 1. - 10 MB default maximum,
configurable per agency. - Private Supabase Storage bucket,
e.g. `candidate-cvs`. - Use short-lived signed URLs after
authorization. - Validate extension, MIME type, size and file signature
where practical. - Replacement CV creates a new version; previous
versions remain. - Do not send empty or unusable extracted text to
Gemini. - Extraction failures enter manual review; scanned-PDF OCR is
optional and must be evaluated separately. - Manual text corrections
must be attributable and must not alter the original uploaded file.

Recommended object path:
`applications/{application_id}/cv/{cv_version_id}/{safe_filename}`

Do not put candidate names or email addresses in object paths.

### 5.10 `application_answers`

  Column              Type            Rules
  ------------------- --------------- ----------------------------
  `id`                `uuid`          PK
  `application_id`    `uuid`          FK → applications
  `job_question_id`   `uuid`          FK → job_questions
  `answer_text`       `text`          Text answer
  `answer_json`       `jsonb`         Optional structured answer
  `created_at`        `timestamptz`   Default now

Unique `(application_id, job_question_id)`. Assessment prompts must
distinguish evidence from CV content and candidate-provided answers.

### 5.11 `assessments`

Immutable record of each AI assessment attempt/result.

  ----------------------------------------------------------------------------
  Column                      Type                    Rules
  --------------------------- ----------------------- ------------------------
  `id`                        `uuid`                  PK

  `application_id`            `uuid`                  FK → applications

  `cv_version_id`             `uuid`                  FK → cv_versions

  `job_version_id`            `uuid`                  FK → job_versions

  `assessment_number`         `integer`               Unique per application

  `status`                    `text`                  `queued`, `processing`,
                                                      `completed`,
                                                      `needs_manual_review`,
                                                      `failed`

  `provider`                  `text`                  `gemini` initially

  `model_name`                `text`                  Exact model identifier

  `prompt_version`            `text`                  Prompt/template version

  `output_schema_version`     `text`                  Structured output
                                                      version

  `threshold_shortlist_min`   `numeric(5,2)`          Snapshot

  `threshold_maybe_min`       `numeric(5,2)`          Snapshot

  `score`                     `numeric(5,2)`          Nullable; 0--100

  `ai_recommendation`         `text`                  `shortlist`, `maybe`,
                                                      `review_for_rejection`

  `strengths`                 `jsonb`                 Structured
                                                      evidence-backed list

  `gaps`                      `jsonb`                 Structured list

  `missing_information`       `jsonb`                 Items requiring
                                                      verification

  `criterion_results`         `jsonb`                 Criterion score/evidence
                                                      breakdown

  `screening_questions`       `jsonb`                 Suggested follow-up
                                                      questions

  `raw_output`                `jsonb`                 Validated provider
                                                      output; restricted

  `error_code`                `text`                  Nullable

  `error_summary`             `text`                  Sanitized

  `started_at` /              `timestamptz`           Nullable
  `completed_at`                                      

  `created_by`                `uuid`                  Nullable for automatic
                                                      flow

  `created_at`                `timestamptz`           Default now
  ----------------------------------------------------------------------------

Rules: - Reassessment creates a new row; never overwrite a previous
completed assessment. - Store exact CV version, job version,
provider/model, prompt/schema versions and thresholds. - Completed AI
output is immutable. - Recruiters cannot edit original AI score,
strengths, gaps or recommendation. - Human overrides are stored
separately. - AI never automatically changes recruitment status. -
Validate Gemini structured output against a strict schema before marking
completed. - Avoid storing unnecessary personal data in raw output or
logs.

### 5.12 `assessment_overrides`

Human decision kept separate from AI output.

  Column             Type            Rules
  ------------------ --------------- -------------------------------
  `id`               `uuid`          PK
  `assessment_id`    `uuid`          FK → assessments
  `application_id`   `uuid`          FK → applications
  `decision`         `text`          Human decision/recommendation
  `reason`           `text`          Required
  `decided_by`       `uuid`          FK → profiles
  `created_at`       `timestamptz`   Default now

Preserve all overrides. Do not mutate the original AI assessment.

### 5.13 `application_status_history`

Append-only record of recruitment stage changes.

  Column              Type            Rules
  ------------------- --------------- ------------------------------------
  `id`                `uuid`          PK
  `application_id`    `uuid`          FK → applications
  `previous_status`   `text`          Nullable for initial status
  `new_status`        `text`          Required
  `changed_by`        `uuid`          Nullable for trusted system action
  `change_reason`     `text`          Optional
  `created_at`        `timestamptz`   Default now

A single server/database operation must update application status and
insert history in the same transaction. Recruiters may make non-linear
transitions on assigned applications. Sensitive changes may require
confirmation. Rejection status alone must not send an email.

### 5.14 `assignment_history`

  Column                    Type            Rules
  ------------------------- --------------- -------------------------
  `id`                      `uuid`          PK
  `application_id`          `uuid`          FK → applications
  `previous_recruiter_id`   `uuid`          FK → profiles, nullable
  `new_recruiter_id`        `uuid`          FK → profiles, nullable
  `changed_by`              `uuid`          FK → profiles
  `reason`                  `text`          Optional
  `created_at`              `timestamptz`   Default now

Only Admins assign or reassign in Phase 1. On recruiter deactivation,
assigned applications become unassigned, each change is recorded, and
the Admin is prompted to redistribute them. Former recruiter actions
remain historically attributed.

### 5.15 `processing_jobs`

Durable queue for CV extraction and assessment orchestration.

  ------------------------------------------------------------------------
  Column                  Type                    Rules
  ----------------------- ----------------------- ------------------------
  `id`                    `uuid`                  PK

  `job_type`              `text`                  `extract_cv`,
                                                  `assess_application`

  `application_id`        `uuid`                  FK → applications

  `cv_version_id`         `uuid`                  FK → cv_versions,
                                                  nullable

  `assessment_id`         `uuid`                  FK → assessments,
                                                  nullable

  `status`                `text`                  `queued`, `processing`,
                                                  `completed`,
                                                  `retry_wait`,
                                                  `needs_manual_review`,
                                                  `failed`

  `priority`              `integer`               Default 0

  `attempt_count`         `integer`               Default 0

  `max_attempts`          `integer`               Default 3 total attempts

  `available_at`          `timestamptz`           Default now

  `locked_at`             `timestamptz`           Nullable

  `locked_by`             `text`                  Nullable worker ID

  `lease_expires_at`      `timestamptz`           Nullable

  `idempotency_key`       `text`                  Unique

  `last_error_code`       `text`                  Nullable

  `last_error_summary`    `text`                  Nullable

  `created_at` /          `timestamptz`           Standard timestamps
  `updated_at`                                    
  ------------------------------------------------------------------------

Queue claiming must be atomic through a PostgreSQL RPC/function using
row locking such as `FOR UPDATE SKIP LOCKED`. Use leases to recover work
after worker crashes. Use idempotency keys so duplicate triggers cannot
create duplicate results. Retry transient failures with increasing
delays; permanent validation errors go to manual review.

### 5.16 `integration_sync_tasks`

Phase 1 table for reliable Google Sheets synchronization.

  Column                        Type            Rules
  ----------------------------- --------------- --------------------------------------------
  `id`                          `uuid`          PK
  `integration_key`             `text`          Initially `google_sheets`
  `entity_type`                 `text`          e.g. `application`, `assessment`
  `entity_id`                   `uuid`          Related record
  `destination_key`             `text`          Sheet/tab mapping
  `payload`                     `jsonb`         Minimum required fields only
  `status`                      `text`          `queued`, `processing`, `synced`, `failed`
  `attempt_count`               `integer`       Default 0
  `next_attempt_at`             `timestamptz`   Nullable
  `last_error`                  `text`          Sanitized
  `synced_at`                   `timestamptz`   Nullable
  `created_at` / `updated_at`   `timestamptz`   Standard timestamps

Use stable idempotency keys and a stored destination row key so retries
update the correct row instead of creating duplicates. Never sync raw CV
files or full extracted CV text. Supabase remains authoritative during
Sheets outages.

### 5.17 `activity_logs`

Append-only audit trail.

  Column               Type            Rules
  -------------------- --------------- ----------------------------------------
  `id`                 `uuid`          PK
  `actor_profile_id`   `uuid`          FK → profiles, nullable
  `actor_type`         `text`          `user`, `system`, `integration`
  `action`             `text`          Stable action key
  `entity_type`        `text`          e.g. `application`, `candidate`, `job`
  `entity_id`          `uuid`          Related record
  `summary`            `text`          Human-readable
  `metadata`           `jsonb`         Minimal non-sensitive context
  `created_at`         `timestamptz`   Default now

Log job create/publish/update, candidate changes/merge, CV upload,
assessment trigger/completion/failure, status changes, assignments, user
changes and deletion approvals. Never log passwords, tokens, full CV
text or unnecessary sensitive information. Ordinary users cannot
update/delete audit records.

### 5.18 `consent_records`

  -----------------------------------------------------------------------------
  Column                     Type                    Rules
  -------------------------- ----------------------- --------------------------
  `id`                       `uuid`                  PK

  `candidate_id`             `uuid`                  FK → candidates

  `application_id`           `uuid`                  FK → applications

  `consent_type`             `text`                  e.g. `cv_ai_processing`,
                                                     `privacy_notice`

  `basis`                    `text`                  `consent` or configured
                                                     lawful-basis label

  `policy_version`           `text`                  Privacy notice version

  `confirmed_by_candidate`   `boolean`               Public checkbox state

  `declared_by_profile_id`   `uuid`                  Staff member for manual
                                                     registration

  `captured_at`              `timestamptz`           Required

  `capture_method`           `text`                  `public_form`,
                                                     `manual_entry`, `other`
  -----------------------------------------------------------------------------

Public submissions capture the required explicit consent checkbox,
policy version and timestamp. Manual entry records the staff member and
the candidate permission/other lawful basis declared. The agency must
approve its legal wording and lawful basis before production.

------------------------------------------------------------------------

## 6. Later-phase schema additions

Create these tables when the corresponding feature is implemented; do
not build unused workflows prematurely.

### 6.1 `internal_notes` --- Phase 2

`id uuid PK`, `application_id uuid FK`, `author_profile_id uuid FK`,
`body text`, `created_at timestamptz`. Notes belong to applications, not
shared candidate profiles.

### 6.2 `interviews` --- Phase 2

`id uuid PK`, `application_id uuid FK`, `scheduled_start timestamptz`,
`scheduled_end timestamptz`, `format text` (`online`, `in_person`),
`meeting_url text nullable`, `location text nullable`,
`interviewer_profile_id uuid nullable`,
`interviewer_name text nullable`, `notes text nullable`, `status text`
(`scheduled`, `completed`, `cancelled`, `rescheduled`),
`created_by uuid FK`, timestamps. Validate end time after start time.
Calendar integration is not MVP.

### 6.3 `notifications` --- Phase 2

`id uuid PK`, `recipient_profile_id uuid FK`, `event_type text`,
`title text`, `body text`, `entity_type text nullable`,
`entity_id uuid nullable`, `read_at timestamptz nullable`,
`created_at timestamptz`. Notifications are recipient-specific and link
to relevant dashboard records.

### 6.4 `email_tasks` --- Phase 1 minimum confirmation; Phase 2 expansion

`id uuid PK`, `application_id uuid nullable`, `recipient_email text`,
`template_key text`, `template_version text`, `subject text`,
`rendered_payload jsonb`, `status text`, `requires_approval boolean`,
`approved_by uuid nullable`, `approved_at timestamptz nullable`,
`provider text` (initially Gmail), `provider_message_id text nullable`,
`attempt_count integer`, `last_error text nullable`, timestamps.

Use statuses `queued`, `processing`, `sent`, `failed`,
`awaiting_approval`, `cancelled`. Candidate application confirmation may
be sent automatically. Rejection/outcome emails require recruiter review
and explicit approval. Provider integration must remain replaceable.

### 6.5 `candidate_merge_logs` --- Phase 1 when merge is implemented

`id uuid PK`, `primary_candidate_id uuid FK`,
`merged_candidate_id uuid FK`, `merged_by uuid FK`,
`field_resolution jsonb`, `created_at timestamptz`. Execute merges
transactionally, preserve all related records, resolve field conflicts
explicitly and archive the duplicate.

### 6.6 `retention_reviews` --- Phase 3

`id uuid PK`, `candidate_id uuid FK`, `review_due_at timestamptz`,
`status text` (`pending`, `approved_for_deletion`, `retained`,
`completed`), `reviewed_by uuid nullable`,
`reviewed_at timestamptz nullable`, `decision_reason text nullable`,
`completed_at timestamptz nullable`.

Expiry must not trigger automatic deletion. Admin approval is required.
The deletion workflow must account for database records, CV files,
Sheets copies and external/backups retention limitations.

------------------------------------------------------------------------

## 7. Constraints and indexes

Enforce these rules in PostgreSQL:

  ------------------------------------------------------------------------------
  Requirement                         Enforcement
  ----------------------------------- ------------------------------------------
  Candidate email unique              Unique index on
                                      `candidates.normalized_email`

  One application per candidate/job   Unique `(candidate_id, job_id)`

  Unique application reference        Unique `application_ref`

  Unique job reference                Unique `job_ref`

  Job version number unique           Unique `(job_id, version_number)`

  CV version number unique            Unique `(application_id, version_number)`

  One current CV per application      Partial unique index on
                                      `application_id WHERE is_current = true`

  Assessment number unique            Unique
                                      `(application_id, assessment_number)`

  Answer unique per                   Unique `(application_id, job_question_id)`
  question/application                

  Queue idempotency                   Unique `idempotency_key`

  Score range                         Check `score >= 0 AND score <= 100`

  CV size                             Check positive size; enforce configured
                                      limit server-side

  Recruiter active                    Server/database validation on assignment
  ------------------------------------------------------------------------------

Recommended indexes: - `applications(status, created_at DESC)` -
`applications(job_id, status, created_at DESC)` -
`applications(assigned_recruiter_id, status, created_at DESC)` -
`applications(candidate_id, created_at DESC)` -
`assessments(application_id, created_at DESC)` -
`cv_versions(application_id, created_at DESC)` -
`processing_jobs(status, available_at, priority DESC)` -
`integration_sync_tasks(status, next_attempt_at)` -
`application_status_history(application_id, created_at DESC)` -
`activity_logs(entity_type, entity_id, created_at DESC)`

Use `pg_trgm` for partial candidate name/email search only if needed.
Avoid indexing every column; validate query plans against realistic
data.

------------------------------------------------------------------------

## 8. Supabase RLS and permission model

RLS must be enabled on every table exposed through the Supabase API.
Next.js server authorization is an additional layer, not a replacement.

### 8.1 Permission matrix

  -----------------------------------------------------------------------------
  Capability                                    Admin                 Recruiter
  ------------------------- ------------------------- -------------------------
  View all                                        Yes                       Yes
  candidates/applications                             

  Edit candidate profile                          Yes   If assigned to at least
                                                       one application for that
                                                                      candidate

  Edit application                                Yes     Assigned applications
                                                                           only

  View unassigned                                 Yes            Yes, read-only
  applications                                        

  Assign/reassign                                 Yes                        No
  applications                                        

  Create/edit/publish jobs                        Yes             No in Phase 1

  View jobs                                       Yes                       Yes

  Trigger assessment                              Yes     Assigned applications

  View assessment history                         Yes                       Yes

  Override AI                                     Yes     Assigned applications
  recommendation                                      

  Invite/deactivate staff                         Yes                        No

  Approve deletion                                Yes                        No

  Manage agency settings                          Yes                        No

  View audit history                             Full Relevant agency activity;
                                                       restrict sensitive admin
                                                                         events
  -----------------------------------------------------------------------------

### 8.2 RLS implementation

Create carefully reviewed SQL helper functions such as: -
`current_user_role()` - `is_active_staff()` - `is_admin()` -
`can_edit_application(application_id)` -
`can_edit_candidate(candidate_id)`

Security-definer functions must set a fixed safe `search_path`, avoid
unsafe dynamic SQL and have controlled ownership.

Illustrative policy intent:

``` sql
CREATE POLICY "active staff can read applications"
ON public.applications
FOR SELECT TO authenticated
USING (public.is_active_staff());

CREATE POLICY "admin or assigned recruiter can update applications"
ON public.applications
FOR UPDATE TO authenticated
USING (
  public.is_admin()
  OR assigned_recruiter_id = auth.uid()
)
WITH CHECK (
  public.is_admin()
  OR assigned_recruiter_id = auth.uid()
);
```

This example is not a complete production policy. Add
column-level/server-side controls so recruiters cannot alter
`assigned_recruiter_id`, `candidate_id`, `job_id`, references or
protected system fields. Prefer controlled RPCs/server operations for
assignment, status changes, candidate merge, queue claiming and other
sensitive mutations rather than broad table updates.

Candidate profile updates: Admin, or recruiter assigned to at least one
application belonging to that candidate.

CVs, extracted text and assessments require authenticated staff access
under the same role/ownership rules. Storage objects remain private.
Generate short-lived signed URLs only after server-side authorization.

### 8.3 Public application security

Anonymous applicants must not receive general read access to candidates,
applications, assessments, CVs or staff tables.

Public submission must pass through a Next.js server endpoint that: 1.
Confirms job is published and loads the current published job version.
2. Validates required fields, custom questions and consent. 3. Applies
rate limiting and bot/spam protection. 4. Normalizes email and checks
for an existing candidate. 5. Creates candidate/application/CV metadata
using a transaction-safe operation. 6. Relies on the database unique
constraint to block duplicate candidate/job applications. 7. Creates
durable processing, email and sync tasks. 8. Returns only a confirmation
and non-sensitive application reference.

Use a short-lived signed upload URL or controlled upload endpoint. Bind
upload authorization to a pending submission/session. Verify file
metadata server-side after upload. Never expose the Supabase
service-role key to the browser.

### 8.4 Secrets and credentials

-   Supabase service-role key: server-only, never `NEXT_PUBLIC_*`.
-   n8n Supabase credentials: stored in n8n credential storage, least
    privilege where feasible.
-   Gemini and Gmail credentials: n8n credential storage.
-   Google Sheets OAuth: n8n credential storage.
-   Rotate credentials after staff/contractor changes or incidents.
-   Keep secrets out of Git, logs, prompts and client bundles.

------------------------------------------------------------------------

## 9. n8n workflow architecture

### 9.1 Public application flow

1.  Candidate opens a dedicated job link.
2.  Next.js confirms job is published and loads the current form
    version.
3.  Candidate submits details, answers, CV and required consent.
4.  Next.js validates and persists candidate/application/CV metadata.
5.  PostgreSQL duplicate constraint blocks repeat application to the
    same job.
6.  Assessment and processing queue tasks are created.
7.  Google Sheets sync task and confirmation email task are queued.
8.  Candidate receives immediate on-screen confirmation.
9.  n8n claims processing task and extracts CV text.
10. Gemini assesses CV and application answers against the exact job
    version.
11. Structured result is validated and written to Supabase.
12. n8n syncs the relevant summary to the correct existing Google Sheets
    destination.
13. Dashboard reflects processing, assessment and sync state.

### 9.2 Manual application flow

1.  Recruiter searches for candidate by normalized email.
2.  Existing profile is selected or a new profile is created.
3.  Recruiter selects job and uploads CV.
4.  Application is created with source `manual_entry`.
5.  Registering staff member and declared lawful basis are recorded.
6.  Job default recruiter is assigned if configured; otherwise
    unassigned.
7.  Recruiter triggers assessment when ready.
8.  The same extraction and Gemini pipeline is used.
9.  Result is stored in Supabase and synchronized to Sheets.
10. Registration, upload and assessment actions are recorded.

### 9.3 Atomic queue claiming and retries

Use a PostgreSQL RPC to claim eligible tasks in batches: - Select
queued/retry-wait tasks where `available_at <= now()`. - Lock rows using
`FOR UPDATE SKIP LOCKED`. - Set status to processing, worker identity,
lock timestamp and lease expiry. - Return claimed task details.

On success: - Persist result first. - Mark queue task completed. - Make
result persistence idempotent.

On transient failure: - Increment attempt count. - Retry with increasing
delay. - Recommended default: **3 total attempts** for assessment
tasks. - After exhaustion, set `needs_manual_review` and notify
appropriate staff.

On worker crash: - Recovery worker finds expired leases and requeues
eligible work. - Stale workers must not overwrite a newer successful
result; verify lease ownership and task identity before committing.

### 9.4 Gemini output contract

Require structured JSON and validate it before persistence. Example:

``` json
{
  "overall_score": 82,
  "recommendation": "shortlist",
  "criterion_results": [
    {
      "criterion_key": "technical_skills",
      "score": 88,
      "evidence": ["Evidence from CV or application answer"],
      "gaps": []
    }
  ],
  "strengths": ["Evidence-backed strength"],
  "gaps": ["Requirement not clearly demonstrated"],
  "missing_information": ["Information to verify"],
  "screening_questions": ["Suggested follow-up question"],
  "evidence_sources": {
    "cv": true,
    "application_answers": true
  }
}
```

Missing information in a CV is not proof that a candidate lacks a skill
or qualification. Require the model to distinguish CV evidence from
application-answer evidence. Persist provider/model, prompt/schema
version, job version, CV version and threshold snapshots.

### 9.5 Google Sheets synchronization

Preserve the existing two destination routing rules: - Shortlist/Maybe →
Talent Pool sheet. - Review-for-rejection/fallback/manual review → Human
Review sheet.

Implementation requirements: - Map actual existing headers explicitly;
do not assume column order. - Confirm spreadsheet IDs, tabs and header
mappings during implementation. - Sync only required summary fields;
never raw CV files or full extracted CV text. - Use stable application
reference and stored destination row key to update rows idempotently. -
Track status, attempt count, next attempt and last error in
`integration_sync_tasks`. - Sheets failure never rolls back or deletes
Supabase application records.

------------------------------------------------------------------------

## 10. Email architecture

Gmail is the initial provider through n8n. Keep application logic
provider-independent.

Phase 1: - Candidate application confirmation. - Minimal staff
notifications where included in Phase 1. - Delivery attempt/status
tracking.

Phase 2: - Interview invitations and changes. - Screening-question
communications. - Shortlist and outcome communications. -
Recruiter-approved rejection emails.

Sensitive rejection emails must be prepared from an approved template,
reviewed/edited and explicitly approved by a recruiter before sending.
Changing an application to `rejected` must not automatically send an
email.

Templates should be agency-branded and versioned. Store provider message
IDs and sanitized errors. Verify Gmail sending limits and operational
suitability before the live pilot.

------------------------------------------------------------------------

## 11. CV security and privacy

-   Private Storage bucket only.
-   Short-lived signed URLs after authorization.
-   PDF/DOCX only in Phase 1; 10 MB default configurable limit.
-   Sanitize filenames and use UUID-based object paths.
-   Validate file extension, MIME type, size and actual file signature
    where practical.
-   Evaluate malware scanning; if not included in Phase 1, document the
    residual risk and restrict processing.
-   Extract asynchronously. Never send empty, corrupt or
    password-protected content to Gemini.
-   Do not log CV text, tokens, passwords or unnecessary personal
    information.
-   Send only minimum necessary data to Gemini.
-   Confirm provider data handling and agency privacy obligations before
    production.
-   Capture public consent/policy version and manual-entry lawful-basis
    declaration.
-   Define agency retention period. Expiry creates an Admin review, not
    automatic deletion.
-   Deletion must address Supabase data, Storage files and Sheets
    copies, and document external provider/backup retention limitations.

------------------------------------------------------------------------

## 12. Operational reliability

Track at minimum: - Public application submission success/failure. - CV
upload and extraction status. - Assessment queue age, attempts and
status. - n8n execution failures. - Gemini errors and rate limits. -
Google Sheets sync backlog/failures. - Email delivery failures. -
Supabase database and Storage errors.

Phase 1 needs enough visibility to diagnose a failed candidate journey,
even if the full Admin System Health page is Phase 3.

An application remains available in Supabase when a downstream service
fails. Show explicit processing/sync states; do not imply the
application was lost.

------------------------------------------------------------------------

## 13. Migration and implementation strategy

Use checked-in Supabase SQL migrations. Do not make undocumented
production schema changes manually.

Recommended migration order:

1.  Extensions, timestamp helpers and reference-number generator.
2.  `profiles`, role helpers and invitation/activation foundations.
3.  `agency_settings`.
4.  `jobs`, `job_versions`, `job_criteria`, `job_questions`.
5.  `candidates`, `applications`, constraints and indexes.
6.  Private Storage bucket and policies.
7.  `cv_versions`, `application_answers`, `consent_records`.
8.  `assessments`, `assessment_overrides`, `processing_jobs`.
9.  `application_status_history`, `assignment_history`, `activity_logs`.
10. `integration_sync_tasks` and minimum `email_tasks`.
11. RLS policies and automated security tests.
12. Phase 2 tables when features are scheduled.

For every migration: - Test on Development Supabase first. - Use
synthetic seed data. - Run schema, constraint and RLS tests. - Back up
Production before major changes. - Do not rewrite already-applied
migrations; create a new migration. - Document recovery/rollback
strategy.

### 13.1 Existing n8n workflow integration

Before modifying the working workflow: - Inspect and document its
current input/output contract. - Identify the existing Gemini model and
prompt. - Confirm Google Sheets IDs, tabs, headers and routing. - Verify
PDF/DOCX extraction node/service and its limits. - Preserve the current
assessment logic initially unless required changes are identified. - Add
stable application, CV version and assessment IDs to the workflow
contract. - Make writes to Supabase idempotent. - Test with synthetic
CVs before switching production traffic.

------------------------------------------------------------------------

## 14. Delivery phases

### Phase 1 --- Production-ready pilot

-   Invitation-only Admin and Recruiter authentication.
-   Role-based access and RLS.
-   Agency branding/settings foundation.
-   Job management, versioning, publishing and dedicated application
    links.
-   Job-specific form questions and configurable phone field.
-   Candidate profiles and normalized-email matching.
-   Applications, references and duplicate prevention.
-   Basic recruiter assignment/reassignment.
-   PDF/DOCX upload, private storage and CV version history.
-   CV extraction and manual recovery.
-   Existing n8n + Gemini assessment workflow.
-   Immutable assessment history and human recommendation override.
-   Recruitment pipeline, status history and Withdrawn status.
-   Durable processing queue, retries and failure states.
-   Google Sheets secondary sync and retry status.
-   Candidate application confirmation.
-   Consent capture and essential audit records.
-   Essential operational visibility and secure backup foundations.

### Phase 2

-   Internal notes.
-   Interview scheduling.
-   In-dashboard notifications.
-   Expanded candidate/recruiter email workflows and approval.
-   Advanced recruiter workload tools.
-   Analytics, reports and CSV/XLSX exports.
-   Expanded search and filtering.

### Phase 3

-   Full Admin System Health page.
-   Retention review and Admin-approved deletion workflow.
-   Advanced backup/recovery controls and restore tooling.
-   Additional integrations and provider options.
-   Further operational and reporting enhancements.

Security, RLS, consent/privacy, basic auditability and reliable backups
are foundational and must not be deferred.

------------------------------------------------------------------------

## 15. Phase 1 acceptance tests

### 15.1 Public application end-to-end

1.  Admin creates and publishes a job.
2.  System generates a dedicated application link.
3.  Candidate opens it and sees correct job version and questions.
4.  Candidate submits valid details, answers, consent and a PDF/DOCX
    within size limit.
5.  Candidate profile is created or matched by normalized email.
6.  Application is created with unique reference and correct job
    version.
7.  Repeat application for same candidate/job is blocked.
8.  Same candidate can apply to a different job.
9.  CV is stored privately and extraction is queued.
10. n8n extracts usable text and Gemini receives correct job criteria
    and application answers.
11. Assessment is saved with exact CV/job/prompt/model/threshold
    versions.
12. Dashboard displays application and assessment.
13. Correct Google Sheets destination is synchronized.
14. Candidate receives confirmation email.
15. Recruiter reviews and updates recruitment status.
16. Activity and status history are recorded.

Test n8n unavailable, Gemini failures, extraction failures, Sheets/email
failure, concurrent duplicate submissions, invalid file types, oversized
files and inactive job links.

### 15.2 Manual application end-to-end

1.  Recruiter searches by email and selects/creates candidate.
2.  Recruiter selects job and uploads CV.
3.  Application is created with source `manual_entry`.
4.  Registering staff member and lawful-basis declaration are recorded.
5.  Assignment follows job default or remains unassigned.
6.  Recruiter triggers assessment.
7.  Same extraction/Gemini pipeline runs.
8.  Result is persisted and shown in dashboard.
9.  Correct Sheets destination is synchronized.
10. Activity records registration, upload and assessment trigger.
11. Reassessment creates a new assessment row.
12. Duplicate candidate/job application is blocked.

### 15.3 Access-control tests

-   Recruiter can view unassigned application but cannot edit it.
-   Recruiter cannot edit another recruiter's assigned application.
-   Recruiter can edit their own assigned application.
-   Recruiter can edit a candidate profile only if assigned to at least
    one of that candidate's applications.
-   Admin can view/edit all agency records.
-   Recruiter cannot change their own role or assign/reassign
    applications.
-   Deactivated staff lose access.
-   Anonymous users cannot query candidate, application, CV, assessment
    or staff tables.
-   Unauthorized users cannot obtain CV signed URLs.
-   Test RLS directly through Supabase API, not only through the Next.js
    UI.

------------------------------------------------------------------------

## 16. Instructions for Codex

1.  Read the PRD and TRD before implementation. This document
    supplements them.
2.  Inspect the repository and existing n8n workflow first. Report what
    exists before proposing replacements.
3.  Do not generate the whole application in one pass. Implement a
    vertical slice and verify it before proceeding.
4.  Start with migrations, RLS tests and a small end-to-end workflow.
5.  Keep Supabase authoritative; Google Sheets is secondary.
6.  Never expose service-role keys or n8n credentials in browser code.
7.  Never create a public CV bucket.
8.  Never collapse candidates and applications into one table.
9.  Never overwrite completed assessments during reassessment.
10. Never let AI recommendations automatically change recruitment
    status.
11. Enforce assigned-application edit permissions on the server and in
    RLS.
12. Use transactions/RPCs for duplicate-safe application creation,
    assignments, status changes, candidate merges and queue claiming.
13. Build loading, empty, error, retry and manual-review states.
14. Use synthetic data in Development and Demo.
15. If a requirement is ambiguous, state the ambiguity and propose the
    smallest safe implementation rather than inventing a large feature.

### Technical verification items (not further product discovery)

Confirm during implementation: - Exact existing n8n input/output and
Gemini model identifier. - Existing Google Sheets IDs, tabs, headers and
routing. - PDF/DOCX extraction approach and runtime/file limits. -
Vercel, Supabase and n8n plan limits and backup capabilities. -
Rate-limit and bot-protection approach for public submissions. -
Agency-approved privacy wording, lawful basis and retention duration. -
Retry policy: this document recommends three total attempts, not three
additional retries.

------------------------------------------------------------------------

**End of document**
