# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.1  
**Status:** Proposed implementation contract --- approval required before implementation  
**Supersedes:** v1.0 only after explicit approval  
**Related documents:** PRD v1.0, TRD v1.0, System Architecture & Database Schema v1.0, Detailed Implementation Plan v1.0

## Change history

- **v1.1:** Cross-referenced the supplied workflow export and execution findings; clarified the assessment schema, canonical processing states and transitions, idempotency and stale-worker fencing, Supabase access boundaries, communication approval rules, and verified versus unverified Sheets routing.
- **v1.0:** Proposed integration contract based on the workflow proof of concept and approved planning documents.

This document remains proposed. It does not claim that the Supabase integration has been implemented or tested. It supersedes v1.0 only after explicit human approval.

## 1. Purpose

This contract defines the integration between the XK Recruiter Dashboard (Next.js + Supabase) and n8n for CV extraction, AI-assisted assessment, result validation, persistence, and secondary integrations.

The supplied `XK Recruiter` export is evidence of an exported configuration, not proof of live credentials or successful execution. The export uses pasted CV text and a hardcoded BIM Lead job description. The production integration must adapt the useful assessment logic without rebuilding the working behavior unnecessarily.

## 2. Confirmed architectural decisions

1. Supabase is the source of truth for candidates, applications, CV versions, job versions, assessments, processing tasks, and integration status.
2. Google Sheets is a secondary destination. Sheets failure must never lose the authoritative Supabase record.
3. The dashboard owns public application forms and authenticated recruiter actions. The n8n form is not the production application interface.
4. n8n owns background orchestration: task claiming, CV extraction, Gemini calls, output validation, persistence, and external side effects.
5. Google Gemini is the initial AI provider. Existing useful assessment logic may be retained.
6. AI recommendations never change recruitment status or send rejection emails automatically.
7. Reassessment creates a new immutable assessment record.
8. Credentials remain server-side and are never exposed to the browser.

## 3. Existing workflow baseline and evidence

### 3.1 Exported configuration

The inspected file was `C:\Users\BJ\Downloads\XK Recruiter (2).json`. The requested repository path `docs/reference/XK_Recruiter_Workflow_Export.json` was not present. The exported workflow is named `XK Recruiter`, is inactive in the export (`active: false`), and has these relevant connected nodes:

- `Application Form` collects Full name, Email, CV text, and required consent.
- `Prepare CV + Job Spec` maps those values and attaches a hardcoded BIM Lead job specification.
- `AI Score CV` calls the connected Gemini model. The export identifies `models/gemini-2.5-flash` on the primary Gemini model node.
- `Clean AI Output` parses JSON, joins software and sectors arrays into strings, adds candidate email and `date_added`, and emits a manual-review-shaped fallback on parse failure.
- `Route by Result` uses exact, case-sensitive matches for `Shortlist`, `Maybe`, and `Review for rejection`; unmatched values use the fallback output.
- `Alert Recruiter`, `Send Screening Questions`, `Save to Talent Pool`, and `Log for Human Review` provide the downstream side effects.
- Disconnected manual/test nodes include `When clicking ‘Execute workflow’`, `Edit Fields`, and `Code in JavaScript1`; they are not part of the connected application-form path.

The exported main connections are:

- Application Form → Prepare CV + Job Spec → AI Score CV → Clean AI Output → Route by Result.
- Route output 0 (Shortlist) → Alert Recruiter and Save to Talent Pool.
- Route output 1 (Maybe) → Save to Talent Pool and Basic LLM Chain1, which then sends screening questions.
- Route output 2 (Review for rejection) → Log for Human Review.
- Route output 3 (fallback) → Log for Human Review.

### 3.2 Execution evidence supplied with this task

The supplied execution findings state that:

- `Prepare CV + Job Spec` received candidate name, email, CV text, and the BIM Lead job description.
- `AI Score CV` generated a structured assessment.
- `Clean AI Output` parsed and normalized it and added email and date.
- The test score was **5/100** with recommendation `Review for rejection`.
- Only `Human Review` executed and persisted the candidate record.
- `Save to Talent Pool` did not execute in that run.

Therefore the low-score Human Review route is verified for that execution. This is not evidence of a routing defect. Shortlist and Maybe routing remain unverified. The execution does not prove that Supabase integration exists or works.

### Known limitations and discrepancies

- The export uses pasted CV text, not PDF/DOCX upload, private storage, or extraction.
- The job description and assessment criteria are hardcoded rather than retrieved from an immutable job version.
- The export does not persist to Supabase and does not show a durable queue, claim lease, idempotency strategy, or recovery implementation.
- `Alert Recruiter` has recipient expression `{{ $('Clean AI Output').item.json.email }}`, which is the candidate email, although its content is recruiter-facing. This is a defect requiring correction and live configuration verification.
- The Maybe branch automatically sends screening questions. The development workflow must instead create a pending communication for recruiter approval.
- Exported Sheets cached names and IDs are configuration evidence only; they do not prove current live tabs, headers, credentials, or successful connectivity.
- The export alone cannot establish live credential validity or provider limits.

## 4. Responsibility boundaries

| Component | Responsibility |
|---|---|
| Next.js public route | Validate submission, consent, candidate/application, secure CV upload, and queue creation |
| Authenticated dashboard | Authorized manual applications and assessment requests |
| Supabase | Authoritative records, versions, criteria, answers, queue, assessments, sync tasks, and audit history |
| Supabase Storage | Private original CV files |
| n8n | Claim tasks, retrieve records/files, extract text, call Gemini, validate output, persist results, and run secondary integrations |
| Gemini | Structured AI-assisted assessment from supplied evidence and criteria |
| Google Sheets | Secondary mapped records for Talent Pool and Human Review |
| Gmail | Configured recruiter notifications and approved candidate communications |

## 5. Trigger and queue contract

### 5.1 Preferred trigger

Use a durable Supabase-backed queue. The dashboard creates a processing task; n8n polls and claims eligible tasks atomically through narrowly scoped database RPC functions. A webhook may wake the workflow, but the queue remains authoritative.

### 5.2 Assessment task data and canonical states

Each task requires at least: `id`, `task_type`, `application_id`, `cv_version_id`, `job_version_id`, `status`, `attempt_count`, `max_attempts`, `idempotency_key`, claim metadata, sanitized error metadata, and timestamps.

The one canonical state list is:

`queued` → `processing` → `succeeded`

Transient failure may move `processing` → `retrying` → `processing`. A non-recoverable failure or exhausted retry policy may move to `needs_manual_review` or `failed`. `succeeded`, `needs_manual_review`, and `failed` are terminal for that task. A reassessment creates a new task and assessment; it never overwrites a prior assessment.

### 5.3 Atomic claiming, idempotency, and stale-worker fencing

- Use a unique idempotency key for each logical processing request. Enforce uniqueness in the database for the task and, where appropriate, the assessment and sync-task identities.
- Claiming must atomically set `processing`, attempt/lease metadata, and a monotonically increasing claim generation or fencing token.
- Every worker update must include the task ID, claim generation, and valid lease. An expired worker must affect zero rows and must not overwrite a newer worker’s result.
- Persist the immutable assessment at most once for a processing task using a database uniqueness constraint and an atomic persistence operation.
- Create Sheets sync and email tasks with stable idempotency keys. Retries must upsert or no-op against those identities rather than append duplicate side effects.
- After partial completion, retry by checking durable task/assessment/sync state first. A successful persisted assessment must not be recreated merely because a later side effect failed.

Polling cadence, lease duration, retry delay, concurrency, and attempt limits remain to be verified against the actual n8n hosting plan and workload.

## 6. n8n input contract

n8n claims a task ID, then retrieves authoritative records from Supabase using a trusted server-side integration path. It must not trust arbitrary browser-supplied candidate or job content. The task must resolve the application/candidate, exact CV version and private object path, exact job version, criteria and thresholds, application answers, source, and consent/lawful-basis metadata.

Validate all application, candidate, CV, job, and version relationships before processing. Send Gemini only necessary assessment evidence; do not send unnecessary email, phone, address, or governance metadata.

## 7. CV retrieval and extraction

Retrieve the original CV through short-lived signed access or a secured server-side storage API. Validate type and size, support PDF and DOCX, extract text with a selected and verified method, detect empty/corrupt/encrypted/unusable results, and never send unusable text to Gemini. Preserve the original, restrict extracted-text access, and route extraction failure to manual review with a sanitized error and recruiter notification. OCR is not assumed until verified.

## 8. Dynamic job context and versioning

Remove the hardcoded job description from production. Retrieve the immutable `job_version_id` and its criteria, weighting, evidence expectations, and thresholds for each task. Changes create a new job version; historical assessments retain their version.

## 9. Gemini assessment contract

### 9.1 Prompt requirements

The prompt must compare supplied CV/application evidence with retrieved criteria; distinguish evidence from inference; treat missing information as unknown rather than a confirmed gap; avoid protected characteristics; provide supporting evidence; avoid invention; and produce a recommendation rather than a hiring decision.

### 9.2 Proposed structured output

The output is proposed until schema approval and implementation validation:

```json
{
  "schema_version": "1.1",
  "candidate_name_from_cv": "string|null",
  "years_experience": {"value": 0, "confidence": "high|medium|low", "evidence": ["string"]},
  "skills": [{"name": "string", "evidence": "string", "source": "cv|application_answer"}],
  "sectors": ["string"],
  "overall_score": 0,
  "recommendation": "Shortlist|Maybe|Review for rejection",
  "criteria": [{"criterion_id": "string", "criterion_name": "string", "score": 0, "evidence": ["string"], "gaps": ["string"], "missing_information": ["string"]}],
  "strengths": ["string"],
  "gaps": ["string"],
  "missing_information": ["string"],
  "summary": "string"
}
```

Required fields are `schema_version`, `overall_score`, `recommendation`, `criteria`, `strengths`, `gaps`, `missing_information`, and `summary`. `candidate_name_from_cv`, `years_experience`, `skills`, and `sectors` may be null/empty when unsupported by supplied evidence. Scores use the explicit integer scale **0–100**, inclusive. Criterion scores use the same range. Arrays contain strings or objects of the declared shape; no array is silently converted to a string in the persisted assessment. `source` is only `cv` or `application_answer`.

Validation must reject malformed JSON, missing required fields, wrong types, out-of-range/non-integer scores, unsupported recommendations or sources, and evidence fields that are not arrays of strings. Missing information must remain separate from confirmed `gaps`; absence of evidence must not be rewritten as proof of absence. Candidate identity in Supabase remains authoritative.

### 9.3 Score thresholds

Use thresholds stored with the job version. Prototype defaults of 75–100 Shortlist, 45–74 Maybe, and below 45 Review for rejection are defaults only. Prefer deterministic recommendation calculation after validating the score and stored thresholds.

## 10. Assessment persistence

After validation, persist one immutable assessment containing IDs, CV/job versions, task ID, provider/model when available, prompt/schema versions, score, recommendation, criterion results, evidence, strengths, gaps, missing information, completion time, and attempt metadata. Enforce one assessment per processing task. Human status decisions remain separate and auditable.

## 11. Google Sheets synchronization

Supabase persistence occurs first; Sheets is an asynchronous, retryable side effect.

### 11.1 Exported destinations and mapping evidence

The export uses one spreadsheet reference with these cached destinations:

- `Save to Talent Pool`: cached tab `Sheet1`, gid `0`.
- `Log for Human Review`: cached tab `Human Review`, gid `167411319`.

Both nodes map the same fields:

| Sheet column | Source |
|---|---|
| `name` | `$json.name` |
| `years of experience` | `$json.years_experience` |
| `software` | `$json.software` |
| `sector` | `$json.sectors` |
| `score` | `$json.score` |
| `strength` | `$json.strengths` |
| `gaps` | `$json.gaps` |
| `recommendation` | `$json.recommendation` |
| `email` | `$json.email` |
| `date_added` | `$json.date_added` |

These are exported cached configuration values, not proof of live tab names, headers, credentials, or successful connectivity. Do not invent or treat them as final until verified against the live/test spreadsheet.

### 11.2 Routing

Proposed routing remains Shortlist and Maybe → Talent Pool; Review for rejection and fallback/manual-review results → Human Review. The supplied execution verified only the low-score Human Review path. Shortlist and Maybe branches require execution testing. This routing is an AI recommendation destination, not the recruitment status.

### 11.3 Reliability

Create a durable sync task after assessment commit, use a stable idempotency key, track state/attempts/errors/timestamps, retry bounded transient failures, expose persistent failures to System Health, never roll back Supabase, and never sync CV files or full CV text.

## 12. Email and notification contract

Email must be driven by durable tasks/events, not uncontrolled AI branch side effects.

### Recruiter notifications

Recipients must come from configured agency notification settings. The export’s `Alert Recruiter` recipient expression resolves to the candidate email despite recruiter-facing content; this must be corrected in the development workflow and verified against live configuration. Do not use a candidate email as a recruiter recipient.

### Candidate communications

Application confirmation may be sent after successful submission. AI-generated screening questions must be saved as a pending communication for recruiter review/approval before sending. The exported Maybe branch’s automatic screening-question email is prototype behavior that must change. Rejection communications always require explicit recruiter approval. AI recommendations never change status or send rejection messages automatically.

### Email task record

Track task ID, application, recipient, template/version, approval state, provider, attempts, provider result, timestamps, and sanitized errors. Do not log secrets, full CVs, or unnecessary message content.

## 13. Error handling and retries

Retry bounded transient Supabase/network, CV download, extraction, Gemini rate-limit, and provider failures. Route unsupported/corrupt/empty CVs and exhausted malformed-output retries to manual review. Preserve Supabase on Sheets failure and preserve assessment state on Gmail failure. Reject mismatched application/CV/job references safely. Never put raw CV content, credentials, full signed URLs, or unnecessary PII in error logs.

The initial recommendation is three total assessment attempts including the first, subject to verification against actual n8n/Gemini limits.

## 14. Security requirements

Store credentials in n8n’s credential store; keep secrets server-side; validate inputs, uploads, relationships, webhooks, leases, and replay/idempotency; keep storage private; limit signed access; minimize logs; and audit relevant actions.

Prefer narrowly scoped Supabase RPC functions for task claiming, task updates, immutable assessment persistence, and sync-task creation. RPCs must enforce caller and row authorization, relationship checks, claim-generation checks, and uniqueness rules. If service-role access is unavoidable, restrict it to trusted server-side n8n execution, isolate the credential, prohibit browser exposure, and enforce the same operation-specific checks in the workflow/database. Unrestricted access must not be granted for implementation convenience.

## 15. Dashboard processing states

Use only the canonical states from Section 5.2: `queued`, `processing`, `retrying`, `succeeded`, `needs_manual_review`, and `failed`. Display creation time, last attempt, retry count, last successful step, and safe error summary. Restrict sensitive technical detail to Admin/System Health views.

## 16. Incremental implementation sequence

1. Verify live Sheets tabs, headers, routing, and test connectivity.
2. Verify Gemini model, prompt, and output behavior.
3. Correct and verify recruiter notification recipients.
4. Select and test PDF/DOCX extraction.
5. Finalize schema and validation.
6. Confirm queue/schema/RPC permissions against the approved architecture.
7. Duplicate the existing workflow for development; do not modify the original.
8. Add queue polling, atomic claim, lease, and fencing.
9. Retrieve application, CV, job version, criteria, and answers from Supabase.
10. Retrieve the private CV and extract text.
11. Adapt Gemini to dynamic criteria and structured output.
12. Validate output and persist the immutable assessment.
13. Add asynchronous Sheets synchronization.
14. Add durable email tasks and approval behavior.
15. Add retries, recovery, idempotency, and failure visibility.
16. Run end-to-end tests before directing production traffic.

## 17. Acceptance tests

### Successful assessment

- A valid task is claimed with a valid fencing token.
- Correct application, CV version, job version, criteria, and answers reach processing.
- PDF and DOCX extraction produce usable text.
- Gemini output passes schema, type, source, and 0–100 range validation.
- Exactly one immutable assessment is created.
- The task succeeds and a single idempotent Sheets sync task is created.
- The appropriate destination is updated asynchronously when the branch is tested.
- Recruitment status is unchanged.

### Reassessment

A new task and assessment are created; the previous assessment remains unchanged; CV/job versions are correct.

### Duplicate/replay and stale-worker protection

Reprocessing does not create duplicate assessments or Sheets rows; a retry after partial completion is safe; an expired worker cannot overwrite a newer result; duplicate claims are rejected by task/claim-generation rules.

### Failure handling

Corrupt/unsupported CVs go to manual review; malformed output retries then goes to manual review; Sheets failure preserves Supabase; Gmail failure preserves the assessment; expired leases recover; and authorized staff see useful non-sensitive errors.

### Communication approval

Recruiter notifications use configured recruiter recipients; screening questions are pending until approval; rejection email cannot send without explicit approval; and no AI recommendation changes recruitment status.

### Security

Public users cannot access other records/CVs; recruiters cannot retrieve secrets; n8n rejects mismatched relationships; signed CV access expires; RPCs enforce least privilege and claim fencing; and consent/lawful-basis metadata is auditable.

## 18. Items to verify during implementation

Do not invent these values:

- Exact n8n version, hosting plan, and limits.
- Exact live Gemini model settings and provider limits.
- PDF/DOCX extraction method and OCR requirement.
- Live spreadsheet ID, tab names, headers, routing, and connectivity.
- Correct configured recruiter notification recipients.
- Agency approval policy and templates for screening questions and other candidate communications.
- Supabase RPC design, credential approach, and database permissions.
- Queue polling, lease, fencing, retry, concurrency, and alert settings.
- Final schema/prompt versions and schema enforcement implementation.
- Gmail limits and sending configuration.

## 19. Codex guardrails

- Read this contract and all approved planning documents before implementation.
- Do not modify the original workflow; use a separate development workflow.
- Do not hardcode job descriptions, candidate data, credentials, spreadsheet IDs, or recipients in application code.
- Do not expose service-role or provider secrets client-side.
- Do not use Sheets as the source of truth.
- Do not let AI recommendations change status or send rejection messages.
- Do not overwrite assessments during reassessment.
- Implement one task at a time and run acceptance tests.
- If live workflow/database behavior differs from this contract, stop and report the discrepancy before changing architecture.

---

**Document status:** Proposed integration contract v1.1. Approval is required before implementation. v1.0 remains unchanged. Live provider configuration and full end-to-end behavior remain to be verified.
