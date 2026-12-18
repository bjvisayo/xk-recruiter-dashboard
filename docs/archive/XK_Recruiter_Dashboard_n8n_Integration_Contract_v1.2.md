# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.2  
**Status:** Proposed implementation contract --- approval required before implementation  
**Supersedes:** v1.1 only after explicit approval  
**Related documents:** PRD v1.0, TRD v1.0, System Architecture & Database Schema v1.0, Detailed Implementation Plan v1.0

## Change history

- **v1.2:** Corrected processing states and task field names to match the approved architecture; defined claim-generation fencing; aligned the proposed Sheets and email-task behavior with the approved tables; clarified the Human Review gid discrepancy; made weighted deterministic recommendation calculation authoritative; and defined nullable, insufficient-evidence, and disagreement handling.
- **v1.1:** Cross-referenced the supplied workflow export and execution findings; clarified assessment schema, queue protection, Supabase access, communication approval, and verified versus unverified Sheets routing.
- **v1.0:** Proposed integration contract based on the workflow proof of concept and approved planning documents.

This document remains proposed. It does not claim that the Supabase integration has been implemented or tested. It supersedes v1.1 only after explicit human approval.

## 1. Purpose

This contract defines the integration between the XK Recruiter Dashboard (Next.js + Supabase) and n8n for CV extraction, AI-assisted assessment, result validation, persistence, Google Sheets synchronization, and email tasks.

The supplied workflow export is evidence of exported configuration, not proof of live credentials or successful execution. The export uses pasted CV text and a hardcoded BIM Lead job description. Production work must adapt the useful assessment logic without modifying the original workflow.

## 2. Confirmed architectural decisions

1. Supabase is the source of truth for candidates, applications, CV versions, job versions, assessments, processing jobs, integration sync tasks, email tasks, and audit history.
2. Google Sheets is a secondary destination. A Sheets outage must never lose the authoritative Supabase record.
3. The dashboard owns public application forms and authenticated recruiter actions. The n8n form is not the production application interface.
4. n8n owns background orchestration: task claiming, CV extraction, Gemini calls, output validation, persistence, and secondary side effects.
5. Google Gemini is the initial AI provider.
6. AI recommendations never change recruitment status or send rejection emails automatically.
7. Reassessment creates a new immutable assessment record.
8. Credentials remain server-side and are never exposed to the browser.

## 3. Existing workflow baseline and evidence

### 3.1 Exported configuration

The rechecked export is `C:\Users\BJ\Downloads\XK Recruiter (2).json`. The requested repository path `docs/reference/XK_Recruiter_Workflow_Export.json` is not present. The exported workflow is named `XK Recruiter` and is inactive (`active: false`).

Relevant nodes and connections:

- `Application Form` collects Full name, Email, pasted CV text, and required consent.
- `Prepare CV + Job Spec` maps those values and attaches a hardcoded BIM Lead job specification.
- `AI Score CV` uses the connected Gemini model; the export identifies `models/gemini-2.5-flash` on the primary model node.
- `Clean AI Output` parses JSON, joins software and sectors arrays into strings, adds email and `date_added`, and emits a fallback object on parse failure.
- `Route by Result` uses exact, case-sensitive matches for `Shortlist`, `Maybe`, and `Review for rejection`; unmatched values use fallback output.
- Shortlist output connects to `Alert Recruiter` and `Save to Talent Pool`.
- Maybe output connects to `Save to Talent Pool` and the screening-question LLM chain.
- Review-for-rejection and fallback outputs connect to `Log for Human Review`.
- Manual/test nodes are disconnected from the application-form path.

The export’s `Alert Recruiter` recipient expression resolves to the candidate email while its message is recruiter-facing. The Maybe branch automatically sends screening questions. Both behaviors require correction in the development workflow.

### 3.2 Execution evidence

The supplied successful execution findings state that `Prepare CV + Job Spec` received candidate name, email, CV text, and the BIM Lead job description; `AI Score CV` generated structured assessment output; `Clean AI Output` parsed and normalized it; and the test candidate scored **5/100** with recommendation `Review for rejection`. Only `Human Review` executed and persisted the candidate record. `Save to Talent Pool` did not execute.

The low-score Human Review path is therefore verified for that execution and must not be described as a routing defect. Shortlist and Maybe routes remain unverified. These findings do not prove Supabase integration exists or works.

### 3.3 Human Review gid discrepancy

The earlier v1.0 contract recorded `gid=128551382`. Rechecking the actual downloaded export shows the `Log for Human Review` node configured with cached tab name `Human Review` and `gid=167411319`; `Save to Talent Pool` is configured with cached tab `Sheet1` and `gid=0`.

For v1.2, `167411319` is recorded as the value in the currently inspected export, not as a verified live value. The discrepancy with the earlier export/contract remains unresolved until the live or approved test spreadsheet is checked. No live spreadsheet identifier, tab, header, or credential is inferred from this discrepancy.

## 4. Responsibility boundaries

| Component | Responsibility |
|---|---|
| Next.js public route | Validate submission, consent, candidate/application, secure CV upload, and queue creation |
| Authenticated dashboard | Authorized manual applications and assessment requests |
| Supabase | Authoritative records, versions, criteria, answers, processing jobs, assessments, sync tasks, email tasks, and audit history |
| Supabase Storage | Private original CV files |
| n8n | Claim jobs, retrieve records/files, extract text, call Gemini, validate output, persist results, and run secondary integrations |
| Gemini | Structured AI-assisted assessment from supplied evidence and criteria |
| Google Sheets | Secondary mapped records for Talent Pool and Human Review |
| Gmail | Configured recruiter notifications and approved candidate communications |

## 5. Trigger and processing-job contract

### 5.1 Preferred trigger

Use the durable Supabase `processing_jobs` queue. The dashboard creates a job and n8n polls and claims eligible work atomically through a narrowly scoped PostgreSQL RPC. A webhook may wake the workflow, but the database job remains authoritative.

### 5.2 Approved `processing_jobs` fields

The contract uses the approved table names from the architecture document:

| Field | Approved meaning |
|---|---|
| `id` | UUID primary key |
| `job_type` | `extract_cv` or `assess_application` |
| `application_id` | Related application UUID |
| `cv_version_id` | Related CV version UUID, nullable |
| `assessment_id` | Related assessment UUID, nullable |
| `status` | `queued`, `processing`, `completed`, `retry_wait`, `needs_manual_review`, or `failed` |
| `priority` | Integer, default 0 |
| `attempt_count` | Integer, default 0 |
| `max_attempts` | Integer, default 3 total attempts |
| `available_at` | Time at or after which the job may be claimed |
| `locked_at` | Claim timestamp |
| `locked_by` | Worker identifier |
| `lease_expires_at` | Claim lease expiry |
| `idempotency_key` | Unique logical request identity |
| `last_error_code` | Sanitized error code, nullable |
| `last_error_summary` | Sanitized error summary, nullable |
| `created_at`, `updated_at` | Standard timestamps |

The v1.1 names `task_type`, `succeeded`, `retrying`, `created_at`/`updated_at` as a generic task model are not the approved stored schema. In this contract they are replaced by `job_type`, `completed`, and `retry_wait`.

### 5.3 Proposed schema amendments

These are proposals, not existing approved columns. They require explicit architecture/schema approval before migration:

- `job_version_id uuid NOT NULL REFERENCES job_versions(id)` for `job_type = 'assess_application'`, so a worker has an explicit immutable job-version reference rather than relying on an indirect lookup. A check constraint should require it for assessment jobs and permit it to be null for extraction-only jobs where appropriate.
- `claim_generation bigint NOT NULL DEFAULT 0`, incremented atomically on each successful claim. This is the fencing value used by every worker mutation.
- If the implementation requires a non-secret per-claim token, an additional `claim_token uuid` may be used; it is not required if `claim_generation`, `locked_by`, and the lease are sufficient.

The existing approved unique `idempotency_key` constraint remains mandatory. Any amendment must preserve the approved foreign keys, status values, three-attempt default, and indexes.

### 5.4 Canonical stored states and transitions

The canonical stored values are:

`queued`, `processing`, `completed`, `retry_wait`, `needs_manual_review`, `failed`.

Valid transitions:

- `queued` → `processing` after an atomic claim.
- `processing` → `completed` after successful extraction/assessment persistence and required authoritative updates.
- `processing` → `retry_wait` for a transient failure when attempts remain; set `available_at` to the next retry time.
- `retry_wait` → `processing` after the job becomes available and is claimed again.
- `processing` → `needs_manual_review` for unusable input, invalid output after permitted retries, or exhausted attempts where staff intervention is required.
- `processing` → `failed` for a permanent unrecoverable job/reference/permission failure that cannot be resolved by ordinary recruiter review.
- A recovered expired lease returns an eligible job to claimable processing work without allowing the old worker to mutate it.

`completed`, `needs_manual_review`, and `failed` are terminal states for that job. `retry_wait` is not terminal. No transition may silently convert an assessment failure into a low score or rejection.

Dashboard labels may be friendlier: for example, `completed` may display as “Succeeded” and `retry_wait` as “Retry scheduled” or “Retrying”. Those labels must not be written into the database status column.

### 5.5 Claim ownership and stale-worker protection

The claim RPC must select `queued` or eligible `retry_wait` jobs using `FOR UPDATE SKIP LOCKED`, atomically set `status='processing'`, increment `attempt_count` and `claim_generation`, set `locked_by`, `locked_at`, `lease_expires_at`, and return the complete claim tuple.

Every worker update or result-persistence RPC must require:

`id = claimed_job_id`, `status = 'processing'`, `locked_by = worker_id`, `claim_generation = returned_generation`, and `lease_expires_at > now()`.

The database must perform the ownership check and mutation atomically. A zero-row result means the worker lost ownership; it must stop and must not retry the side effect under the stale claim. Assessment persistence and the transition to `completed` should occur in one guarded transaction, or the persistence RPC must be idempotent and repeat the same ownership/fencing check. A unique task/assessment identity prevents a second immutable assessment.

Recovery may requeue an expired lease only through a guarded database operation that advances the claim generation. An expired worker’s later update then fails the generation/lease predicate and cannot overwrite a newer result.

## 6. n8n input contract

n8n claims a job ID, then retrieves authoritative records from Supabase through trusted server-side access. It must resolve application/candidate, CV version and private object path, explicit job version, criteria and thresholds, answers, source, and consent/lawful-basis metadata. Validate all relationships before processing. Send Gemini only necessary assessment evidence.

## 7. CV retrieval and extraction

Retrieve the original CV through short-lived signed access or a secured server-side API. Validate type and size, support PDF and DOCX, detect empty/corrupt/encrypted/unusable extraction, and never send unusable text to Gemini. Preserve the original CV, restrict extracted-text access, and route extraction failures to manual review with sanitized errors and recruiter notification. OCR is not assumed until verified.

## 8. Dynamic job context and versioning

Production must not use the exported hardcoded job description. Retrieve the exact immutable `job_version_id`, description, criteria, weights, evidence expectations, and thresholds. Assessment-affecting changes create a new job version; historical assessments retain their snapshot.

## 9. Gemini assessment contract

### 9.1 Prompt requirements

Use only supplied CV and application-answer evidence; distinguish sources; treat missing information as unknown; avoid protected characteristics; provide evidence; do not invent qualifications; and produce an input to a deterministic calculation, not a final hiring decision.

### 9.2 Proposed structured output and validation

The provider payload is proposed and must be validated before persistence:

```json
{
  "schema_version": "1.2",
  "candidate_name_from_cv": "string|null",
  "years_experience": {"value": 0, "confidence": "high|medium|low", "evidence": ["string"]},
  "skills": [{"name": "string", "evidence": "string", "source": "cv|application_answer"}],
  "sectors": ["string"],
  "overall_score": "number|null",
  "provider_recommendation": "Shortlist|Maybe|Review for rejection|null",
  "criteria": [{
    "criterion_id": "string",
    "criterion_name": "string",
    "score": "number|null",
    "evidence": ["string"],
    "gaps": ["string"],
    "missing_information": ["string"],
    "evidence_sufficient": "boolean"
  }],
  "strengths": ["string"],
  "gaps": ["string"],
  "missing_information": ["string"],
  "summary": "string"
}
```

`schema_version`, `criteria`, `strengths`, `gaps`, `missing_information`, and `summary` are required. `candidate_name_from_cv`, `years_experience`, `skills`, `sectors`, `overall_score`, and `provider_recommendation` may be null/empty where the evidence does not support them. A present `years_experience.value` is a number; `confidence` is one of `high`, `medium`, or `low`; all evidence arrays contain strings. `source` is only `cv` or `application_answer`.

Each criterion `score` is a nullable numeric value in the inclusive range 0–100; fractional values are permitted because the approved persisted assessment score is `numeric(5,2)`. Each criterion must have a stable `criterion_id`, a string name, string arrays for evidence/gaps/missing information, and a boolean `evidence_sufficient`. A null score is required when evidence is insufficient; it is not a zero and must not be interpreted as a confirmed skill gap.

Reject malformed JSON, missing required fields, wrong types, invalid enum values, out-of-range scores, non-string array members, duplicate criterion IDs, criteria not present in the immutable job version, and inconsistent null/evidence-sufficiency combinations. Candidate identity in Supabase remains authoritative.

### 9.3 Deterministic score and recommendation calculation

Gemini’s `provider_recommendation` is advisory and never authoritative. The server-side calculation uses the immutable job-version weights:

`overall_score = round(sum(score_i × weight_i for criteria with numeric scores) / sum(weight_i for criteria with numeric scores), 2)`.

The published job version must have non-negative weights and a valid total weight. A criterion with insufficient evidence has a null score, contributes no numerator or denominator weight, and contributes its missing information to the assessment. A required criterion without sufficient evidence sets a `requires_human_review` flag and prevents a Shortlist recommendation; it does not become a confirmed gap or an automatic rejection. If no criteria have a numeric score, the overall score is null and the result requires human review.

The calculated recommendation is authoritative and uses the threshold snapshot: score ≥ `threshold_shortlist_min` → `shortlist`; otherwise score ≥ `threshold_maybe_min` → `maybe`; otherwise `review_for_rejection`. The persisted `ai_recommendation` uses the approved database values `shortlist`, `maybe`, or `review_for_rejection`; UI labels may use “Shortlist”, “Maybe”, and “Review for rejection”. When any required criterion is insufficient, or no score is calculable, the deterministic result is `maybe` with `requires_human_review=true` (and a null overall score when no criterion is scored). This prevents Shortlist without treating missing evidence as rejection; a recruiter must verify the missing information.

If the provider recommendation disagrees with the calculated recommendation, persist the provider value only in validated raw/provider metadata, persist the calculated value as authoritative `ai_recommendation`, record a non-sensitive disagreement flag and calculation version, and route the discrepancy for human review. Do not silently replace the calculated result with Gemini’s label.

### 9.4 Thresholds

Use the job-version snapshot fields `threshold_shortlist_min` and `threshold_maybe_min`. Prototype defaults of 75 and 45 are defaults only, not global hardcoded rules.

## 10. Assessment persistence

Persist one immutable `assessments` row with application, CV version, job version, assessment number, status, provider/model, prompt/schema versions, threshold snapshots, calculated score/recommendation, criterion results, strengths, gaps, missing information, screening questions, validated raw output, and safe errors. Reassessment creates a new row. Recruiters cannot edit the original AI result; overrides remain separate.

The approved assessment status values are `queued`, `processing`, `completed`, `needs_manual_review`, and `failed`. Do not use the processing-job value `retry_wait` as an assessment status unless a separately approved schema amendment adds it.

## 11. Google Sheets synchronization

Supabase persistence occurs first. Sheets synchronization is an asynchronous side effect represented by `integration_sync_tasks`.

### 11.1 Approved sync-task fields

The approved table contains: `id`, `integration_key`, `entity_type`, `entity_id`, `destination_key`, `payload`, `status`, `attempt_count`, `next_attempt_at`, `last_error`, `synced_at`, and timestamps. Approved statuses are `queued`, `processing`, `synced`, and `failed`.

### 11.2 Proposed sync-task amendments

The approved table text requires stable idempotency and a stored destination row key but does not list columns for them. Before implementation, propose adding:

- `idempotency_key text NOT NULL`, unique for the logical destination write.
- `destination_row_key text NOT NULL`, the stable row identity used by the destination.
- A unique constraint on `(integration_key, destination_key, destination_row_key)`; the idempotency key should also be unique.

For this workflow, the proposed identity is `google_sheets:{destination_key}:{application_id}`. The proposed row key is the stable application reference (or an approved equivalent), not a candidate email or mutable display name. If an assessment is intentionally a separate row, its approved identity must be explicit; ordinary reassessment must update the application’s existing destination row rather than append another row.

These are proposed amendments, not existing approved columns. They must be reconciled with the approved architecture before migration.

### 11.3 Mapping and routing evidence

The current export maps `name`, `years of experience`, `software`, `sector`, `score`, `strength`, `gaps`, `recommendation`, `email`, and `date_added`. It does not map CV files or full CV text. The export caches Talent Pool `Sheet1`/gid `0` and Human Review `Human Review`/gid `167411319`; the live value remains unresolved because an earlier contract recorded gid `128551382`.

Proposed routing remains Shortlist/Maybe → Talent Pool and Review for rejection/fallback/manual review → Human Review. The low-score Human Review execution is verified; Shortlist and Maybe remain unverified. Live headers, tab names, spreadsheet IDs, credentials, and routing must be checked before implementation.

### 11.4 Retry and uncertain API outcomes

After a Sheets request times out or returns an uncertain result, do not blindly append. Keep the sync task non-terminal (`processing` until bounded recovery, or `queued` with a retry time), then reconcile by searching the destination for the stable row key/application reference. If the row exists with the intended idempotency key/payload version, mark the task `synced`. If it does not exist, perform one controlled upsert/append under destination serialization. If the destination cannot support reliable lookup or stable keys, stop and mark the task `failed` for operator reconciliation rather than risking a duplicate row.

On a known transient failure, increment `attempt_count`, set `next_attempt_at`, sanitize `last_error`, and return to `queued`. On permanent mapping/authentication failure, set `failed` and expose a controlled retry after correction. Never delete or roll back Supabase data. A Sheets retry must not create duplicate rows.

## 12. Email and communication contract

### 12.1 Approved `email_tasks` fields and states

The approved `email_tasks` schema contains `id`, `application_id`, `recipient_email`, `template_key`, `template_version`, `subject`, `rendered_payload`, `status`, `requires_approval`, `approved_by`, `approved_at`, `provider`, `provider_message_id`, `attempt_count`, `last_error`, and timestamps.

Approved statuses are `queued`, `processing`, `sent`, `failed`, `awaiting_approval`, and `cancelled`. Do not introduce a different state vocabulary without approval.

### 12.2 Approval lifecycle

- Application confirmation: `requires_approval=false`, normally `queued` → `processing` → `sent` or `failed`.
- Screening questions: create an `email_tasks` row with generated content in `rendered_payload`, `requires_approval=true`, and `status=awaiting_approval`. An authorized recruiter may edit the pending payload and approve it; approval records `approved_by` and `approved_at`, then moves the task to `queued`. Rejection/cancellation moves it to `cancelled`.
- Rejection or other sensitive outcome communication: create `awaiting_approval`; changing recruitment status alone does not queue or send it. An authorized recruiter must review/edit and explicitly approve. Only then may it enter `queued` and be sent.
- On send, move to `processing`; record provider message ID only when returned; move to `sent` on provider acceptance or `failed` after bounded retry/permanent failure. Provider acceptance is not proof of recipient receipt.

The export’s automatic Maybe screening-question email must be replaced by this pending-approval lifecycle. Recruiter notification recipients must come from configured agency settings; the export’s `Alert Recruiter` recipient currently resolves to the candidate email and requires correction. AI recommendations never change recruitment status or send rejection communications automatically.

## 13. Error handling and retries

Retry transient Supabase/network, CV download, extraction, Gemini rate-limit, Sheets, and Gmail failures within configured bounds. Route unusable CVs, invalid output after permitted attempts, and exhausted assessment work to `needs_manual_review`; use `failed` for permanent unrecoverable processing errors. Never classify technical failure as a low score or rejection. Do not log raw CV text, credentials, full signed URLs, or unnecessary PII.

The implementation-plan default is three total assessment attempts including the first, subject to verification against actual n8n/Gemini limits.

## 14. Security and permissions

Store credentials in n8n’s credential store. Prefer narrowly scoped Supabase RPCs for claiming, guarded updates, assessment persistence, sync-task creation, and email-task transitions. RPCs must enforce RLS/authorization boundaries, relationship checks, idempotency uniqueness, claim generation, and lease validity. If service-role access is unavoidable, restrict it to trusted server-side n8n execution and never expose it client-side.

## 15. Dashboard processing and integration labels

Stored processing-job values remain the approved database values. Suggested dashboard labels are:

| Stored value | Suggested label |
|---|---|
| `queued` | Queued |
| `processing` | Processing |
| `retry_wait` | Retry scheduled |
| `completed` | Succeeded |
| `needs_manual_review` | Needs manual review |
| `failed` | Failed |

Sheets uses `queued`, `processing`, `synced`, `failed`; email uses the approved email-task states. Display labels must not be written back as stored values. Expose timestamps, attempts, safe errors, and controlled retry actions to authorized staff.

## 16. Incremental implementation sequence

1. Resolve live/test Sheets tabs, headers, spreadsheet reference, row-key strategy, and the gid discrepancy.
2. Verify Gemini model, prompt, schema, weighting, and deterministic calculation.
3. Correct and verify recruiter notification recipients.
4. Select and test PDF/DOCX extraction.
5. Approve any `processing_jobs` and `integration_sync_tasks` schema amendments.
6. Confirm queue RPC, claim-generation fencing, and permissions.
7. Duplicate the original workflow for development; do not modify the original.
8. Add queue polling, atomic claims, leases, and recovery.
9. Retrieve application, CV, job version, criteria, and answers from Supabase.
10. Extract private CV text and validate it.
11. Adapt Gemini to dynamic criteria and the proposed schema.
12. Calculate the authoritative score/recommendation and persist an immutable assessment.
13. Add idempotent asynchronous Sheets synchronization.
14. Add email tasks and approval behavior.
15. Add retries, recovery, observability, and failure visibility.
16. Run end-to-end tests before production traffic.

## 17. Acceptance tests

### Successful assessment

- A valid `processing_jobs` row is claimed with a returned claim generation.
- Correct application, CV version, job version, criteria, and answers are loaded.
- PDF/DOCX extraction produces usable text.
- Gemini output passes nested schema, type, enum, and 0–100 validation.
- Weighted deterministic calculation produces the authoritative persisted score/recommendation.
- Exactly one immutable assessment is created and the job becomes `completed`.
- One idempotent Sheets sync task is created; the tested route updates the correct destination without duplicate rows.
- Recruitment status is unchanged.

### Reassessment

A new processing job and assessment are created; the prior assessment remains unchanged; versions and thresholds are correct.

### Claim and duplicate protection

Concurrent workers cannot claim the same job; stale workers cannot update state or persist results; duplicate idempotency keys do not create duplicate assessments, sync tasks, or destination rows.

### Insufficient evidence and recommendation disagreement

Null criterion scores remain distinct from zero; missing information is preserved; required-criterion uncertainty prevents Shortlist and is surfaced for human review; Gemini/provider recommendation disagreement leaves the deterministic result authoritative and records the discrepancy.

### Sheets failure and uncertain outcome

Sheets failure preserves Supabase; a timeout is reconciled by stable row key before retry; retry does not append a duplicate row; permanent failure is visible and manually recoverable.

### Email approval

Confirmation may send automatically; screening questions and rejection/outcome communications remain `awaiting_approval` until an authorized recruiter approves; approval metadata is recorded; unapproved or cancelled tasks cannot send.

### Security

Public users cannot access other records/CVs; n8n rejects mismatched references; signed CV access expires; RPCs enforce least privilege and claim fencing; secrets and full CV content are not logged; consent/lawful-basis metadata is auditable.

## 18. Items to verify during implementation

Do not invent these values:

- Live spreadsheet ID, tab names, headers, row-key support, routing, and the correct Human Review gid.
- Exact n8n version, hosting plan, concurrency, and limits.
- Exact live Gemini model settings and provider limits.
- PDF/DOCX extraction method and OCR requirement.
- Configured recruiter recipients and agency email templates.
- Final approval policy for screening questions and candidate outcomes.
- Proposed schema amendments, RPC signatures, RLS permissions, and claim-generation implementation.
- Queue lease, polling, retry, fencing, and alert settings.
- Final schema/prompt/calculation versions.
- Gmail sending limits and provider configuration.

## 19. Codex guardrails

- Read this contract and all approved planning documents before implementation.
- Do not modify v1.1, the approved planning documents, source code, or the original workflow as part of this documentation task.
- Do not invent provider configuration, live spreadsheet values, credentials, or execution evidence.
- Keep Supabase authoritative and Sheets secondary.
- Do not let AI recommendations change recruitment status or send rejection communications.
- Do not overwrite assessments during reassessment.
- Treat all schema amendments in this document as proposals requiring approval.
- Implement one approved task at a time and run its acceptance tests.
- If live workflow/database behavior differs from this contract, stop and report the discrepancy before changing architecture.

---

**Document status:** Proposed integration contract v1.2. Approval is required before implementation. v1.1 and the approved planning documents remain unchanged. Live provider configuration and full end-to-end behavior remain to be verified.
