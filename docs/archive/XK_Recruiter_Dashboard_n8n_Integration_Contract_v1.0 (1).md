# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.0\
**Status:** Proposed implementation contract --- approval required
before implementation\
**Related documents:** PRD v1.0, TRD v1.0, System Architecture &
Database Schema v1.0, Detailed Implementation Plan v1.0

## 1. Purpose

This document defines the integration contract between the XK Recruiter
Dashboard (Next.js + Supabase) and n8n, which orchestrates CV
extraction, AI-assisted assessment, result validation, and secondary
integrations.

The supplied `XK Recruiter` workflow is a working proof of concept. It
demonstrates Gemini-based CV assessment, recommendation routing,
screening-question generation, Google Sheets output, and Gmail
notifications. It currently uses pasted CV text and a hardcoded BIM Lead
job description. The objective is to adapt this working logic, not
rebuild it unnecessarily.

This is a design contract. It does not claim that the integration has
already been implemented or tested.

## 2. Confirmed architectural decisions

1.  Supabase is the system of record for candidates, applications, CV
    versions, job versions, assessments, processing tasks, and
    integration status.
2.  Google Sheets remains a secondary synchronized destination. A Sheets
    outage must never lose the authoritative Supabase record.
3.  The dashboard owns public application forms and authenticated
    recruiter actions. The n8n-hosted form is not the production
    application interface.
4.  n8n owns background orchestration: task claiming, CV extraction,
    Gemini calls, output validation, persistence, and external side
    effects.
5.  Google Gemini remains the initial AI provider. Preserve the useful
    assessment logic in the existing workflow.
6.  AI recommendations never automatically change recruitment status or
    send rejection emails.
7.  Reassessment creates a new immutable assessment record.
8.  Credentials remain server-side. Never expose Supabase service-role
    keys, Gemini keys, Gmail credentials, or Google Sheets credentials
    to the browser.

## 3. Existing workflow baseline

The supplied export contains:

-   An n8n Application Form trigger collecting full name, email, pasted
    CV text, and consent.
-   A `Prepare CV + Job Spec` node that attaches a hardcoded BIM Lead
    job description.
-   `AI Score CV`, connected to a Google Gemini Chat Model.
-   `Clean AI Output`, which parses JSON and normalizes software and
    sectors.
-   `Route by Result`, routing Shortlist, Maybe, Review for rejection,
    and fallback results.
-   A second Gemini chain generating screening questions from gaps.
-   Google Sheets append nodes for Talent Pool and Human Review.
-   Gmail nodes for recruiter notification and screening questions.
-   Disconnected manual/test-data nodes that are not part of the
    connected application-form path.

### Known limitations

-   The job description is hardcoded.
-   CVs are pasted as text rather than uploaded as PDF/DOCX.
-   The supplied workflow has no dashboard-originated processing
    contract.
-   The supplied workflow does not persist records to Supabase.
-   No durable processing queue, explicit idempotency strategy, or
    retry/recovery handling is visible.
-   The `Alert Recruiter` node appears to address the candidate's email
    while its message is intended for a recruiter. Verify and correct
    this before production.
-   The export alone cannot establish live credential validity or actual
    execution behaviour.

Preserve and adapt the Gemini assessment and recommendation logic.
Replace the fixed form/test-data path with the dashboard-driven
integration.

## 4. Responsibility boundaries

  -----------------------------------------------------------------------
  Component                           Responsibility
  ----------------------------------- -----------------------------------
  Next.js public application route    Validate submission, record
                                      consent, resolve
                                      candidate/application, handle
                                      secure CV upload, enqueue work

  Next.js authenticated dashboard     Allow authorized staff to create
                                      manual applications and request
                                      assessments

  Supabase                            Authoritative records, job
                                      versions, criteria, answers, CV
                                      metadata, assessments, processing
                                      queue, sync tasks, audit history

  Supabase Storage                    Private storage for original CV
                                      files

  n8n                                 Claim tasks, retrieve required
                                      records/files, extract CV text,
                                      call Gemini, validate results,
                                      persist results, run secondary
                                      integrations

  Gemini                              Produce structured AI-assisted
                                      assessment from supplied job
                                      criteria and candidate evidence

  Google Sheets                       Receive secondary mapped records in
                                      Talent Pool and Human Review

  Gmail                               Send configured notifications and
                                      approved candidate communications
  -----------------------------------------------------------------------

## 5. Trigger and queue contract

### 5.1 Preferred trigger

Use a durable Supabase-backed processing queue. The dashboard creates a
processing task in Supabase. n8n polls for eligible tasks and claims
them atomically through a database function/RPC.

The public browser request should not wait for a long-running n8n
execution. A webhook may later be used as a wake-up signal, but the
durable queue record remains authoritative.

### 5.2 Assessment task data

Align exact columns with the approved database schema. Each assessment
task needs, at minimum:

  -----------------------------------------------------------------------
  Field                               Meaning
  ----------------------------------- -----------------------------------
  `id`                                Unique task ID

  `task_type`                         `cv_assessment`

  `application_id`                    Application to assess

  `cv_version_id`                     Exact CV version to assess

  `job_version_id`                    Immutable job version to use

  `status`                            `queued`, `processing`,
                                      `succeeded`, `failed`,
                                      `needs_manual_review`

  `attempt_count`                     Number of attempts made

  `max_attempts`                      Initial recommendation: 3 total
                                      attempts

  `idempotency_key`                   Stable unique key for this request

  `claimed_at`                        Time task was claimed

  `lease_expires_at`                  Claim expiry time

  `last_error_code` /                 Sanitized failure information
  `last_error_message`                

  `created_at` / `updated_at`         Timestamps
  -----------------------------------------------------------------------

A reassessment creates a new task and assessment. It must not overwrite
an earlier assessment.

### 5.3 Atomic claiming and recovery

Use an atomic database function to claim tasks, preferably with row
locking such as `FOR UPDATE SKIP LOCKED`. The function sets processing
status and a lease. A worker may update a task only while it owns a
valid claim. Expired leases must be recoverable, and stale workers must
not overwrite a newer successful result.

Polling cadence, lease duration, retry delay, and concurrency must be
selected based on the actual n8n hosting plan and tested workload. Do
not invent provider limits.

## 6. n8n input contract

n8n should claim a task ID and then retrieve authoritative records from
Supabase using a server-side credential. It should not trust arbitrary
candidate/job content supplied directly by a browser.

The claimed task must resolve to:

-   Processing task ID
-   Application ID and candidate ID
-   CV version ID and private storage object path
-   Job ID and immutable job version ID
-   Candidate name and normalized email, only where needed
-   Job title and full job description
-   Job-specific assessment criteria and thresholds
-   Application question/answer pairs
-   Source and consent/lawful-basis metadata needed for audit

Before processing, verify that the application, candidate, CV version,
job, and job version are correctly related.

### Data minimization

Send Gemini only the information required for assessment. Do not send
candidate email, phone number, home address, or other unnecessary
identifiers. Consent metadata is for governance and audit, not candidate
scoring.

## 7. CV retrieval and extraction

1.  Retrieve the original CV from the private Supabase Storage bucket
    using a short-lived signed URL or secured server-side storage API.
2.  Validate file type and size against the application's upload policy.
3.  Support PDF and DOCX in the MVP.
4.  Extract text using a selected and verified extraction node or
    service.
5.  Detect empty, corrupt, encrypted, or unusable extraction results.
6.  Never send empty or clearly unusable text to Gemini.
7.  If extraction fails, mark the task/application for manual review,
    record a sanitized error, and notify the assigned recruiter.
8.  Preserve the original CV. Extraction must not mutate or replace it.
9.  Restrict access to extracted text because it contains personal data.

Scanned PDFs may require OCR. OCR is not assumed to be included until
the chosen extraction method is verified.

## 8. Dynamic job context and versioning

Remove the hardcoded job description from the production path.

For each task, n8n retrieves the exact immutable `job_version_id`. The
version contains the job description and assessment-affecting
configuration. Retrieve the versioned criteria, including criterion
name, description, weighting/scoring guidance, must-have/nice-to-have
classification, evidence expectations, and score thresholds.

Changes to a job description or assessment criteria create a new job
version. Historical assessments retain the version they were evaluated
against.

## 9. Gemini assessment contract

### 9.1 Prompt requirements

Adapt the existing prompt so that it:

-   Compares candidate evidence with the retrieved job version and
    criteria.
-   Uses only information in the CV and application answers.
-   Distinguishes evidence from inference.
-   Treats missing information as unknown, not proof that a candidate
    lacks a skill.
-   Avoids protected or irrelevant personal characteristics.
-   Provides evidence supporting scores where feasible.
-   Never invents qualifications, experience, software proficiency,
    employers, or achievements.
-   Produces a recommendation, not a hiring decision.

The existing BIM-specific criteria must become job-configurable. They
must not remain universal criteria for every vacancy.

### 9.2 Proposed structured output

This is the logical JSON contract. Implement and validate a formal
schema before persistence.

``` json
{
  "candidate_name_from_cv": "string or null",
  "years_experience": {
    "value": 0,
    "confidence": "high | medium | low",
    "evidence": ["string"]
  },
  "skills": [
    {
      "name": "string",
      "evidence": "string",
      "source": "cv | application_answer"
    }
  ],
  "sectors": ["string"],
  "overall_score": 0,
  "recommendation": "Shortlist | Maybe | Review for rejection",
  "criteria": [
    {
      "criterion_id": "string",
      "criterion_name": "string",
      "score": 0,
      "evidence": ["string"],
      "gaps": ["string"],
      "missing_information": ["string"]
    }
  ],
  "strengths": ["string"],
  "gaps": ["string"],
  "missing_information": ["string"],
  "summary": "string"
}
```

Validation rules:

-   Candidate identity in Supabase remains authoritative; the name
    extracted from a CV is informational only.
-   Overall and criterion scores must be numeric and range-checked.
-   Recommendation must match an allowed value.
-   Malformed or incomplete JSON is not a valid assessment.
-   If validation fails after permitted retries, route the task to
    manual review.

### 9.3 Score thresholds

Use thresholds stored with the relevant job version. The prototype's
75--100 Shortlist, 45--74 Maybe, and below 45 Review for rejection bands
are defaults only, not global hardcoded rules.

Where possible, calculate the recommendation deterministically from the
validated score and stored thresholds rather than relying on Gemini to
perform threshold arithmetic.

## 10. Assessment persistence

After successful validation, n8n creates one immutable assessment record
containing at least:

-   Assessment ID
-   Application ID
-   CV version ID
-   Job version ID
-   Processing task ID
-   AI provider/model identifier, when available
-   Prompt/schema version
-   Score and recommendation
-   Criterion-level results and supporting evidence
-   Strengths, gaps, missing information
-   Completion timestamp and attempt metadata

Do not update the application's recruitment status from the AI
recommendation. Human decisions are recorded separately through the
dashboard with actor, timestamp, and reason.

## 11. Google Sheets synchronization

Supabase persistence happens first. Sheets synchronization is a separate
asynchronous task.

### 11.1 Existing destinations

The supplied export identifies:

-   Talent Pool node: cached tab name `Sheet1`, gid `0`. Confirm the
    actual live tab name and headers.
-   Human Review node: tab `Human Review`, gid `128551382`.

The current field mapping is:

  Sheet column            Source
  ----------------------- ---------------------------
  `name`                  Candidate name
  `years of experience`   Years of experience
  `software`              Extracted software/skills
  `sector`                Sectors
  `score`                 AI score
  `strength`              Strengths
  `gaps`                  Gaps
  `recommendation`        AI recommendation
  `email`                 Candidate email
  `date_added`            Date added

Confirm exact live headers before implementation. Do not assume the
cached node schema is authoritative.

### 11.2 Routing

Preserve the prototype mapping initially:

-   Shortlist and Maybe → Talent Pool
-   Review for rejection and fallback/manual-review results → Human
    Review

This is AI recommendation routing only. It must not be interpreted as
the application's actual recruitment status.

### 11.3 Reliability

-   Create a durable sync task after the Supabase assessment is
    committed.
-   Use a stable idempotency key or row identifier to prevent duplicate
    rows on retries.
-   Track sync state, attempts, last error, and last successful sync
    time.
-   Retry transient failures with bounded backoff.
-   Show persistent failures in System Health.
-   Never roll back or delete Supabase data because Sheets is
    unavailable.
-   Do not sync CV files or full CV text to Sheets.

## 12. Email and notification contract

Email should be initiated from durable email tasks or notification
events, not uncontrolled side effects of an AI branch.

### Recruiter notifications

Potential events include new application, assessment completed, manual
review required, CV extraction failure, and Sheets sync failure.

Recipients must come from agency/recruiter notification settings. Do not
use the candidate's email as the recruiter recipient.

### Candidate communications

Send application confirmation after successful submission. Screening
questions may be generated by AI, but sending should follow the
configured recruiter review/approval process.

Rejection emails require explicit recruiter review and approval. An AI
recommendation alone must never trigger a rejection email.

### Email task record

Track email task ID, related application, recipient, template
identifier/version, approval state where applicable, provider, attempt
count, provider result, timestamps, and sanitized errors. Do not store
secrets or unnecessary message content in logs.

## 13. Error handling and retries

  -----------------------------------------------------------------------
  Failure                             Expected handling
  ----------------------------------- -----------------------------------
  Temporary Supabase/network error    Retry within bounded policy

  CV download failure                 Retry; then manual review

  Unsupported/corrupt/empty CV        Manual review; recruiter may
                                      replace CV

  Extraction service failure          Retry if transient; otherwise
                                      manual review

  Gemini rate limit/transient error   Retry with backoff

  Gemini malformed output             Retry within limit; then manual
                                      review

  Gemini configuration/permanent      Stop repeated retries and alert
  error                               Admin

  Sheets API failure                  Keep Supabase record; retry sync
                                      separately

  Gmail failure                       Keep email task; retry or expose
                                      failure

  Mismatched application/CV/job       Fail safely; do not assess
  references                          incorrect data
  -----------------------------------------------------------------------

Initial recommendation: three total assessment attempts, including the
first. Confirm this against actual n8n and Gemini limits.

Never put raw CV content, credentials, full signed URLs, or unnecessary
personal data in error logs.

## 14. Security requirements

-   Store n8n credentials in n8n's credential store.
-   Never expose Supabase service-role credentials in browser code.
-   Prefer a narrowly scoped integration access pattern where practical.
-   If n8n uses the service-role key, restrict its use to trusted
    workflow execution and validate every task/application/job
    relationship.
-   Validate public application inputs and upload limits before queueing
    work.
-   Keep CV storage private and signed access short-lived.
-   Authenticate any webhook and validate its payload.
-   Avoid logging CV text, secrets, signed URLs, or unnecessary PII.
-   Protect against duplicate execution and replay.
-   Apply least privilege to database functions and integration access.
-   Record relevant processing and administrative actions in the audit
    trail.

## 15. Dashboard processing states

  Processing state        Dashboard meaning
  ----------------------- --------------------------------------------------
  `queued`                Waiting for assessment
  `processing`            CV is being processed
  `succeeded`             Assessment completed
  `retrying`              Temporary failure; another attempt is scheduled
  `needs_manual_review`   Recruiter intervention required
  `failed`                Processing stopped; staff action may be required

Show task creation time, last attempt, retry count, last successful
step, and a safe error summary. Restrict sensitive technical details to
Admin/System Health views.

## 16. Incremental implementation sequence

Do not replace the entire workflow in one change.

1.  Confirm live Google Sheets tab names, headers, and routing.
2.  Verify the working Gemini model and current prompt/output behaviour.
3.  Verify Gmail recipients and notification behaviour; correct the
    recruiter-alert recipient.
4.  Select and test PDF/DOCX extraction.
5.  Finalize the JSON schema and validation approach.
6.  Confirm queue and assessment schema against the approved
    architecture.
7.  Duplicate the existing workflow for development; leave the current
    working workflow untouched.
8.  Add queue polling and atomic task claiming to the development copy.
9.  Retrieve application, CV version, job version, criteria, and answers
    from Supabase.
10. Retrieve the private CV and extract text.
11. Adapt the existing Gemini prompt to dynamic job criteria and
    structured output.
12. Validate output and persist an immutable assessment.
13. Add asynchronous Google Sheets synchronization.
14. Add durable email tasks and approved notification behaviour.
15. Add retries, lease recovery, idempotency, and failure visibility.
16. Run end-to-end tests before directing production traffic to the new
    workflow.

## 17. Acceptance tests

### Successful assessment

-   A valid queued task is claimed.
-   Correct application, CV version, and job version are loaded.
-   Correct job criteria and application answers reach Gemini.
-   PDF and DOCX extraction both produce usable text.
-   Gemini output passes schema and range validation.
-   Exactly one immutable assessment is created.
-   Task is marked succeeded.
-   Correct Sheets destination is updated asynchronously.
-   Recruitment status is unchanged by AI processing.

### Reassessment

-   A new task and assessment record are created.
-   Previous assessment remains unchanged.
-   New assessment references the correct CV and job versions.

### Duplicate/replay protection

-   Reprocessing a task does not create duplicate assessments.
-   Repeated Sheets sync does not create duplicate rows.
-   An expired worker cannot overwrite a newer successful result.

### Failure handling

-   Corrupt/unsupported CV goes to manual review.
-   Malformed Gemini output is retried within policy, then sent to
    manual review.
-   Sheets outage does not lose the Supabase assessment.
-   Gmail failure does not undo the assessment.
-   Expired processing leases can be recovered.
-   Authorized staff can see useful error information without exposure
    of secrets or full CV text.

### Security

-   Public users cannot access other candidates' records or CVs.
-   Recruiters cannot retrieve integration secrets.
-   n8n rejects tasks with mismatched application/CV/job relationships.
-   Signed CV access expires.
-   Consent/lawful-basis metadata is recorded and auditable.

## 18. Items to verify during implementation

Do not invent these values:

-   Exact n8n version and hosting plan/limits.
-   Exact Gemini model identifier and model settings.
-   PDF/DOCX extraction node/service and OCR requirement.
-   Live spreadsheet tab names, headers, and routing.
-   Correct recruiter notification recipient(s).
-   Whether screening questions require recruiter approval before
    sending.
-   Supabase integration credential approach and database function
    permissions.
-   Queue polling interval, lease duration, retry delays, and alert
    thresholds.
-   Final assessment JSON schema and prompt version.
-   Email provider limits and sending configuration.

## 19. Codex guardrails

When implementing this contract:

-   Read this document and all approved planning documents first.
-   Do not modify the original working n8n workflow.
-   Use a separate development workflow for integration work.
-   Do not hardcode job descriptions, candidate data, credentials,
    spreadsheet IDs, or email recipients in application code.
-   Do not expose service-role keys or provider secrets to client-side
    code.
-   Do not use Google Sheets as the source of truth.
-   Do not let AI recommendations change recruitment status or send
    rejection messages.
-   Do not overwrite previous assessments during reassessment.
-   Implement one small task at a time and run its acceptance tests.
-   If the live workflow or database differs from this contract, stop
    and report the discrepancy before silently changing the
    architecture.

------------------------------------------------------------------------

**Document status:** Proposed integration contract. Approval is required
before implementation. Live provider configuration and end-to-end
behaviour remain to be verified during implementation.
