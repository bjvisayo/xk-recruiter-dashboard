# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.3  
**Status:** Proposed implementation contract --- approval required before implementation  
**Supersedes:** v1.2 only after explicit approval  
**Related documents:** PRD v1.0, TRD v1.0, System Architecture & Database Schema v1.0, Detailed Implementation Plan v1.0

## Change history

- **v1.3:** Added weighted evidence coverage and a configurable minimum coverage rule; specified atomic expired-lease recovery and claim-generation invalidation; defined an explicit Sheets `application_id` destination column and legacy reconciliation; separated provider and calculated scores; and defined atomic email approval, claiming, idempotency, and uncertain-outcome recovery.
- **v1.2:** Corrected approved processing states and task field names; defined fencing; aligned proposed Sheets and email behavior; clarified the Human Review gid discrepancy; and made deterministic scoring authoritative.
- **v1.1:** Cross-referenced the workflow export and execution findings and clarified schema, queue, Supabase, communication, and Sheets behavior.
- **v1.0:** Initial proposed integration contract.

This document remains proposed and does not claim that the Supabase integration has been implemented or tested. It supersedes v1.2 only after explicit human approval.

## 1. Purpose

This contract defines the integration between the XK Recruiter Dashboard (Next.js + Supabase) and n8n for CV extraction, AI assessment, validation, persistence, Google Sheets synchronization, and email tasks. The exported workflow is evidence of configuration, not proof of live credentials or successful execution. The original workflow must not be modified as part of this documentation task.

## 2. Confirmed architectural decisions

1. Supabase is the source of truth for candidates, applications, CV versions, job versions, assessments, processing jobs, sync tasks, email tasks, and audit history.
2. Google Sheets is secondary; Sheets failure never loses the Supabase record.
3. The dashboard owns public forms and authenticated recruiter actions; the n8n form is not the production application interface.
4. n8n owns background orchestration, extraction, Gemini calls, validation, persistence, and secondary side effects.
5. Gemini is the initial AI provider.
6. AI recommendations never change recruitment status or send rejection messages automatically.
7. Reassessment creates a new immutable assessment.
8. Credentials remain server-side.

## 3. Existing workflow baseline and evidence

### 3.1 Exported configuration

The rechecked export is `C:\Users\BJ\Downloads\XK Recruiter (2).json`; `docs/reference/XK_Recruiter_Workflow_Export.json` is absent. The workflow is named `XK Recruiter` and is inactive. `Application Form` collects name, email, pasted CV text, and consent; `Prepare CV + Job Spec` adds a hardcoded BIM Lead specification; `AI Score CV` uses the exported Gemini model `models/gemini-2.5-flash`; `Clean AI Output` parses and normalizes output; and `Route by Result` branches on exact `Shortlist`, `Maybe`, and `Review for rejection` values.

Shortlist connects to recruiter alert and Talent Pool; Maybe connects to Talent Pool and the screening-question chain; Review for rejection and fallback connect to Human Review. The export’s recruiter alert uses the candidate email despite recruiter-facing content, and the Maybe branch automatically sends screening questions. These behaviors require correction in a development workflow.

### 3.2 Execution evidence

The supplied successful execution received candidate name, email, CV text, and the BIM Lead job description; Gemini produced structured output; cleanup parsed it; and the test candidate scored **5/100** with `Review for rejection`. Only Human Review executed and persisted the record. Talent Pool did not execute.

The low-score Human Review path is verified for that execution, not a routing defect. Shortlist and Maybe remain unverified. The execution does not prove Supabase integration.

### 3.3 Human Review destination discrepancy

The earlier v1.0 contract recorded `gid=128551382`. The currently inspected export configures Human Review with cached tab name `Human Review` and `gid=167411319`; Talent Pool is cached as `Sheet1`, gid `0`. `167411319` is the current export evidence only. The live/approved test spreadsheet must resolve the discrepancy; no live value is guessed.

## 4. Responsibility boundaries

| Component | Responsibility |
|---|---|
| Next.js public route | Validate submission, consent, candidate/application, CV upload, and queue creation |
| Authenticated dashboard | Authorized manual applications and assessment requests |
| Supabase | Authoritative records, versions, criteria, answers, processing, assessments, sync, email, and audit history |
| Supabase Storage | Private original CV files |
| n8n | Claim jobs, retrieve records/files, extract, call Gemini, validate, persist, and run secondary integrations |
| Gemini | Structured assessment from supplied evidence and criteria |
| Google Sheets | Secondary Talent Pool and Human Review summaries |
| Gmail | Configured recruiter notifications and approved candidate communications |

## 5. Processing-job contract

### 5.1 Approved `processing_jobs` schema

Use the approved fields: `id`, `job_type` (`extract_cv` or `assess_application`), `application_id`, nullable `cv_version_id`, nullable `assessment_id`, `status`, `priority`, `attempt_count`, `max_attempts`, `available_at`, `locked_at`, `locked_by`, `lease_expires_at`, unique `idempotency_key`, nullable `last_error_code`, nullable `last_error_summary`, and timestamps. Approved status values are `queued`, `processing`, `completed`, `retry_wait`, `needs_manual_review`, and `failed`.

The v1.1 generic names `task_type`, `succeeded`, and `retrying` are not stored values. Use `job_type`, `completed`, and `retry_wait`.

### 5.2 Proposed schema amendments

These are proposals, not approved existing columns:

- `job_version_id uuid NOT NULL REFERENCES job_versions(id)` for assessment jobs, with a check requiring it for `assess_application`.
- `claim_generation bigint NOT NULL DEFAULT 0`, incremented on every new claim or recovery.
- Optional `claim_token uuid` only if the approved RPC design requires a per-claim token.

The approved unique `idempotency_key`, foreign keys, status values, indexes, and three-attempt default remain unchanged.

### 5.3 State transitions

Stored values are exactly:

`queued`, `processing`, `completed`, `retry_wait`, `needs_manual_review`, `failed`.

Valid transitions are:

- `queued` → `processing` through atomic claim.
- `processing` → `completed` after guarded, idempotent result persistence.
- `processing` → `retry_wait` after a transient failure when attempts remain; set `available_at` using configured backoff.
- `retry_wait` → `processing` through a new atomic claim.
- `processing` → `needs_manual_review` for unusable input, invalid output after permitted retries, or exhausted work requiring staff intervention.
- `processing` → `failed` for permanent unrecoverable reference, authorization, or configuration failure.

`completed`, `needs_manual_review`, and `failed` are terminal. `retry_wait` is not terminal. Dashboard labels such as “Succeeded” and “Retrying” are display labels only and must not be stored.

### 5.4 Atomic claiming and ownership

The claim RPC selects eligible `queued` or `retry_wait` rows with `FOR UPDATE SKIP LOCKED`, then atomically sets `processing`, increments `attempt_count` and `claim_generation`, sets `locked_by`, `locked_at`, and `lease_expires_at`, and returns the claim tuple.

Every worker mutation, assessment persistence operation, and creation of a side-effect task must verify in the same database operation: job ID, `status='processing'`, worker identity, returned `claim_generation`, and unexpired lease. A zero-row result means the worker no longer owns the job; it must stop and must not perform or retry the side effect under that claim.

### 5.5 Exact expired-lease recovery

Recovery is an atomic RPC that selects only rows satisfying `status='processing' AND lease_expires_at <= now()`, locks them, and advances `claim_generation` before clearing `locked_by`, `locked_at`, and `lease_expires_at`.

- If `attempt_count < max_attempts`, recovery sets `status='retry_wait'`, sets `available_at` to the configured next retry time, and returns the job to the queue.
- If `attempt_count >= max_attempts`, recovery sets `status='needs_manual_review'`, records a sanitized lease-expiry error, and does not schedule another automatic attempt.

The generation increment invalidates the expired worker’s claim before the row becomes retryable. A new worker must claim it and receive the new generation. The expired worker can therefore neither persist an assessment, mark the job completed, update task state, nor create new sync/email side effects. Recovery and claim operations must be atomic; no application-level select-then-update sequence is sufficient.

## 6. n8n input, CV, and job-version contract

n8n claims a job ID and retrieves authoritative application, candidate, CV version/object path, explicit job version, criteria, thresholds, answers, source, and lawful-basis metadata from Supabase. Validate all relationships before processing and send Gemini only necessary evidence.

Retrieve CVs through short-lived signed access or a secured server-side API. Validate PDF/DOCX type and size, detect empty/corrupt/encrypted/unusable extraction, preserve originals, restrict extracted text, and route failures to manual review. OCR is not assumed until verified.

Production must remove the exported hardcoded job description. Retrieve the immutable `job_version_id`, criteria, weights, evidence expectations, and thresholds; historical assessments retain their exact version.

## 7. Assessment contract

### 7.1 Prompt requirements

Use supplied CV and application-answer evidence only; distinguish sources; treat missing evidence as unknown; avoid protected characteristics; provide evidence; avoid invention; and produce an input to deterministic server calculation rather than a hiring decision.

### 7.2 Proposed provider payload

```json
{
  "schema_version": "1.3",
  "candidate_name_from_cv": "string|null",
  "years_experience": {"value": "number|null", "confidence": "high|medium|low|null", "evidence": ["string"]},
  "skills": [{"name": "string", "evidence": "string", "source": "cv|application_answer"}],
  "sectors": ["string"],
  "provider_overall_score": "number|null",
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

`provider_overall_score` is optional advisory Gemini output. It is a nullable numeric 0–100 value and is never used as the authoritative score. `provider_recommendation` is also optional/advisory. The provider may omit either field; omission is not an error and does not become zero.

Required fields are `schema_version`, `criteria`, `strengths`, `gaps`, `missing_information`, and `summary`. Nullable fields remain null when unsupported by evidence. Criterion scores are nullable numbers in 0–100 inclusive, with fractional values allowed for the approved `numeric(5,2)` persistence. A null criterion score is required when evidence is insufficient; it is not zero and is not a confirmed gap. Arrays contain strings or the declared object shape; criterion IDs must be unique and belong to the immutable job version. Reject malformed JSON, wrong types, invalid enums, out-of-range scores, duplicate/unknown criteria, and inconsistent null/evidence flags.

### 7.3 Weighted score and evidence coverage

Let `W_total` be the sum of all non-negative weights in the published job version. Let `W_supported` be the sum of weights for criteria with `evidence_sufficient=true` and a numeric criterion score. The server calculates:

`evidence_coverage_percent = round(100 × W_supported / W_total, 2)`.

If `W_total` is zero, coverage is null and the assessment requires human review. The weighted score is calculated separately:

`calculated_overall_score = round(sum(score_i × weight_i for numerically scored criteria) / sum(weight_i for numerically scored criteria), 2)`.

Missing optional evidence lowers coverage and may reduce the score denominator, but never contributes a zero or confirmed gap. Missing required evidence also lowers coverage, sets `requires_human_review=true`, and is recorded in `missing_information`; it never becomes a zero or confirmed gap. A required criterion with evidence marked insufficient prevents Shortlist. If no criterion has a numeric score, the calculated score is null.

The job version must provide a configurable minimum evidence-coverage threshold. The approved schema currently defines weights but no coverage-threshold column. Proposed amendment: add `min_evidence_coverage_percent numeric(5,2)` to immutable `job_versions`, constrained to 0–100, and snapshot it into each assessment. Until approved, the threshold is an implementation configuration that must not be invented or treated as live configuration.

When coverage is below the configured minimum, the assessment is incomplete for automatic Shortlist purposes: set `requires_human_review=true`, expose coverage and the threshold, and cap the deterministic recommendation at `maybe`. If no score is calculable, use `maybe` with a null calculated score and human-review flag. Never downgrade to `review_for_rejection` solely because evidence is missing.

This coverage and review flag must be visible in the dashboard and assessment metadata so an incomplete assessment cannot appear fully reliable. A result is eligible for automatic Shortlist only when the calculated score meets the threshold, coverage meets the configured minimum, and no required criterion is insufficient.

### 7.4 Authoritative recommendation and score naming

The server-calculated value is authoritative:

- `calculated_overall_score`: the weighted score defined above.
- `provider_overall_score`: optional advisory value returned by Gemini.
- `ai_recommendation`: deterministic recommendation using threshold snapshots: `shortlist`, `maybe`, or `review_for_rejection`.

If Gemini omits `provider_overall_score`, persist it as null and continue calculating from criterion results. If Gemini’s provider score or recommendation disagrees with the calculated result, retain the provider values in validated provider metadata, persist the calculated values as authoritative, record a non-sensitive disagreement flag and calculation version, and route the discrepancy for human review.

The approved `assessments` table currently names its authoritative numeric column `score`. Until a schema amendment is approved, `assessments.score` must mean `calculated_overall_score` only; it must never contain the provider score. Proposed clarity amendment: add explicit `calculated_overall_score numeric(5,2)` and nullable `provider_overall_score numeric(5,2)`, with a documented migration/compatibility treatment for existing `score`. This proposal is not an existing column.

Threshold calculation uses the immutable snapshot: score ≥ `threshold_shortlist_min` → `shortlist`; otherwise score ≥ `threshold_maybe_min` → `maybe`; otherwise `review_for_rejection`, subject to the coverage/required-evidence cap above. AI recommendation never changes recruitment status.

## 8. Assessment persistence

Persist one immutable assessment with application, CV/job versions, assessment number, approved status, provider/model, prompt/schema versions, threshold snapshot, calculated score, provider metadata, coverage, minimum threshold, criterion results, strengths, gaps, missing information, screening questions, validated raw output, and safe errors. Reassessment creates a new row. Recruiter overrides remain separate.

Approved assessment states are `queued`, `processing`, `completed`, `needs_manual_review`, and `failed`; `retry_wait` belongs to `processing_jobs`, not assessments, unless separately approved.

## 9. Google Sheets synchronization

### 9.1 Approved sync-task model

The approved `integration_sync_tasks` fields are `id`, `integration_key`, `entity_type`, `entity_id`, `destination_key`, `payload`, `status`, `attempt_count`, `next_attempt_at`, `last_error`, `synced_at`, and timestamps. Approved states are `queued`, `processing`, `synced`, and `failed`.

Proposed amendments, not existing approved columns, are `idempotency_key text NOT NULL` with a unique constraint, and `destination_row_key text NOT NULL` with a unique constraint on `(integration_key, destination_key, destination_row_key)`. The logical identity is proposed as `google_sheets:{destination_key}:{application_id}`.

### 9.2 Explicit destination identity and legacy rows

Every managed destination must have an explicit `application_id` column containing the stable Supabase application UUID. This is a proposed destination-schema requirement; the exported spreadsheet is not assumed to have it. The row key is `application_id`, not candidate email, name, score, or date.

Before enabling upsert, inspect the live/test sheet headers. If the column is absent, add it only through an approved spreadsheet migration or use a separately approved managed destination; do not pretend the current append-only export supports upsert.

Existing rows without `application_id` enter a legacy reconciliation state. Do not automatically match by email alone or delete duplicates. Reconcile using an exact, approved composite such as application reference plus job, with manual review when the evidence is ambiguous. Assign the correct application ID to the canonical row; record duplicate row references and preserve them until an authorized operator approves archival/removal. New syncs must not append a second row for a reconciled application.

### 9.3 Serialization and lookup failure

Concurrent updates for one application/destination must serialize through a database advisory lock or equivalent per-identity claim, together with the unique sync-task identity. Only one task for `(integration_key, destination_key, application_id)` may be processing at a time.

After a timeout or uncertain Sheets response, do not blindly append. Reconcile by searching the managed `application_id` column and verifying the intended payload/version. If a matching row exists, mark the task `synced`; if absent, perform one controlled write under the per-destination lock. If the destination cannot reliably locate a row, set the task to `failed` with a safe error and require operator reconciliation rather than risking a duplicate. A retry after a known transient error moves through `queued` with `next_attempt_at`; it must never append duplicate rows.

The current export maps name, years of experience, software, sector, score, strength, gaps, recommendation, email, and date_added, with cached Talent Pool `Sheet1`/gid `0` and Human Review `Human Review`/gid `167411319`. The earlier `128551382` value remains unresolved against the live spreadsheet. Shortlist/Maybe → Talent Pool and Review/fallback → Human Review remain proposed routing; only the low-score Human Review execution is verified.

## 10. Email tasks and atomic sending

### 10.1 Approved schema and states

The approved `email_tasks` fields are `id`, `application_id`, `recipient_email`, `template_key`, `template_version`, `subject`, `rendered_payload`, `status`, `requires_approval`, `approved_by`, `approved_at`, `provider`, `provider_message_id`, `attempt_count`, `last_error`, and timestamps. Approved states are `queued`, `processing`, `sent`, `failed`, `awaiting_approval`, and `cancelled`.

Proposed, not existing, claim/idempotency amendments are a unique `idempotency_key`, `locked_by`, `locked_at`, `lease_expires_at`, and `claim_generation`. If these are not added, equivalent atomic RPC state must provide the same guarantees without changing the approved table.

### 10.2 Approval lifecycle

Application confirmation may use `requires_approval=false`: `queued` → `processing` → `sent` or `failed`.

Screening questions and rejection/outcome communications use `requires_approval=true` and begin `awaiting_approval`. An authorized recruiter reviews/edits the rendered payload. An approval RPC must atomically verify task ID, `status='awaiting_approval'`, `requires_approval=true`, actor authorization, and absence of cancellation; then set `approved_by`, `approved_at`, and `status='queued'`. Rejection or cancellation atomically sets `cancelled`. Changing application status alone never sends a rejection.

### 10.3 Guarded claiming, idempotency, and uncertain provider outcomes

The send-claim RPC atomically selects an eligible `queued` task using row locking, sets `processing`, assigns worker/lease/generation fields (or their approved equivalent), and returns the claim. It must reject `awaiting_approval` and `cancelled` tasks. Two workers cannot claim the same task concurrently.

The send operation must use a stable email-task idempotency identity. Before sending, verify the claim and approval fields again. On a known provider success, persist provider message ID and move to `sent` under the same guarded ownership rule. On a known failure, move to `failed` or schedule a bounded retry according to policy.

If the provider outcome is uncertain, do not blindly send a second email. First reconcile using a provider message/idempotency lookup only if the provider capability is verified. If no reliable lookup exists, retain a safe reconciliation state/error and require authorized operator resolution before another send. A stale worker cannot send or mark the task sent after losing its claim. Provider acceptance is not proof of recipient delivery.

Recruiter notifications use configured agency recipients. The exported recruiter alert currently resolves to the candidate email and requires correction. The exported automatic Maybe screening email must become an approval-required pending task.

## 11. Error handling and security

Retry transient network/provider errors within configured bounds; route unusable CVs and exhausted invalid output to manual review; preserve Supabase on Sheets/Gmail failure; and never treat technical failure as a low score or rejection. Do not log CV text, credentials, signed URLs, or unnecessary PII.

Use narrowly scoped Supabase RPCs for claim, recovery, guarded persistence, sync-task creation, email approval, and email claiming. Enforce relationships, RLS/authorization, idempotency, leases, and claim generations server-side. Service-role access, if unavoidable, remains restricted to trusted n8n execution.

## 12. Display labels and observability

Processing display labels may map `queued` → Queued, `processing` → Processing, `retry_wait` → Retry scheduled, `completed` → Succeeded, `needs_manual_review` → Needs manual review, and `failed` → Failed. Sheets and email use their approved stored states. Expose attempts, timestamps, coverage, thresholds, safe errors, and controlled retry/reconciliation actions to authorized staff.

## 13. Incremental implementation sequence

1. Resolve live/test Sheets headers, explicit `application_id`, row identity, serialization, and the Human Review gid discrepancy.
2. Approve processing-job, assessment, sync-task, and email-task amendments or equivalent RPC designs.
3. Verify Gemini model, schema, weights, coverage threshold, and deterministic calculation.
4. Correct recruiter recipients and screening-question approval.
5. Select/test PDF/DOCX extraction.
6. Implement atomic claim, expired-lease recovery, and fencing in a development workflow.
7. Retrieve versioned Supabase data, extract CV, validate output, calculate, and persist immutably.
8. Add idempotent Sheets synchronization and legacy reconciliation.
9. Add atomic email approval/sending and uncertain-outcome recovery.
10. Run end-to-end tests before production traffic.

## 14. Acceptance tests

### Assessment and coverage

- Provider score may be omitted without becoming zero.
- Criterion null scores remain distinct from zero and confirmed gaps.
- Weighted calculated score and evidence coverage are persisted separately.
- Coverage below the configured minimum, or insufficient required evidence, prevents automatic Shortlist and visibly requires review.
- Provider/calculated disagreement leaves the calculated value authoritative.

### Queue and lease recovery

- Concurrent claims are mutually exclusive.
- Expired `processing` jobs atomically become `retry_wait` with a new generation when attempts remain, or `needs_manual_review` when exhausted.
- The expired worker cannot persist results, update state, or create new side effects.

### Sheets

- Managed rows contain stable `application_id`.
- Legacy rows without it are reconciled without email-only guessing or silent deletion.
- Simultaneous updates serialize.
- Timeout reconciliation finds an existing row before retry; no duplicate append occurs.
- Unlocatable destinations fail safely for operator reconciliation.

### Email

- Only an authorized atomic approval moves an approval-required task to `queued`.
- Cancelled/unapproved tasks cannot be claimed or sent.
- Two workers cannot claim one task.
- Uncertain provider outcomes do not cause blind duplicate sends.

### General

Valid PDF/DOCX applications are assessed against the correct versions; one immutable assessment is created; Sheets is asynchronous; recruitment status is unchanged; reassessments preserve history; and secrets/full CV content are not exposed.

## 15. Items to verify during implementation

Do not invent: live spreadsheet ID/tabs/headers and Human Review gid; whether the sheet supports `application_id` and lookup/upsert; provider idempotency/lookup capabilities; n8n/Gemini/Gmail limits; extraction/OCR method; configured notification recipients/templates; final coverage threshold; schema amendments and RPC signatures; lease/backoff settings; and final prompt/schema/calculation versions.

## 16. Codex guardrails

- Do not modify v1.2, approved planning documents, source code, or the original workflow for this documentation task.
- Keep all schema amendments explicitly proposed until approved.
- Keep Supabase authoritative and Sheets secondary.
- Never let AI recommendations change recruitment status or send rejection communications.
- Never overwrite assessments during reassessment.
- If live workflow/database behavior differs, stop and report the discrepancy before changing architecture.

---

**Document status:** Proposed integration contract v1.3. Approval is required before implementation. v1.2 and all approved planning documents remain unchanged. Live provider configuration and full end-to-end behavior remain to be verified.
