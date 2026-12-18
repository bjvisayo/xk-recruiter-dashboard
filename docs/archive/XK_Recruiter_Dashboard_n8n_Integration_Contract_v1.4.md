# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.4  
**Status:** Proposed implementation contract --- approval required before implementation  
**Supersedes:** v1.3 only after explicit approval  
**Related documents:** PRD v1.0, TRD v1.0, System Architecture & Database Schema v1.0, Detailed Implementation Plan v1.0

## Change history

- **v1.4:** Clarified invalid evidence-coverage configuration, made provider/calculated disagreement consistently block automatic Shortlist, specified email retry scheduling without changing approved states, added durable uncertain-email reconciliation and lease-race rules, and restricted legacy Sheets matching to verified unambiguous identifiers.
- **v1.3:** Added evidence coverage, expired-lease recovery, explicit Sheets application identity, separated provider/calculated scores, and guarded email approval/sending.
- **v1.2:** Corrected approved processing states and task names, defined fencing, aligned proposed Sheets/email behavior, clarified the Human Review gid discrepancy, and made deterministic scoring authoritative.
- **v1.1:** Cross-referenced the workflow export and execution findings.

This document remains proposed. It does not claim that the Supabase integration has been implemented or tested. It supersedes v1.3 only after explicit human approval.

## 1. Purpose and architectural decisions

This contract defines the integration between the Next.js/Supabase dashboard and n8n for CV extraction, Gemini assessment, validation, persistence, Google Sheets synchronization, and email tasks.

Supabase is the source of truth. Google Sheets and Gmail are secondary integrations. The dashboard owns public forms and authenticated recruiter actions; the exported n8n form is not the production application interface. AI recommendations never change recruitment status or send rejection communications automatically. Reassessment creates a new immutable assessment. Credentials remain server-side.

The exported workflow is evidence of configuration, not proof of live credentials or successful execution. The original workflow must not be modified.

## 2. Existing workflow evidence

The rechecked export is `C:\Users\BJ\Downloads\XK Recruiter (2).json`; `docs/reference/XK_Recruiter_Workflow_Export.json` is not present. The workflow is `XK Recruiter` and is inactive. It collects pasted CV text and consent, adds a hardcoded BIM Lead job specification, calls the exported `models/gemini-2.5-flash` model, parses output, and routes exact recommendations.

Shortlist connects to recruiter alert and Talent Pool. Maybe connects to Talent Pool and automatic screening questions. Review for rejection and fallback connect to Human Review. The recruiter alert currently addresses the candidate email despite recruiter-facing content. The Maybe screening email is automatic. Both behaviors require correction in a development workflow.

The supplied successful execution produced a **5/100** `Review for rejection` result. Only Human Review executed and persisted the record; Talent Pool did not execute. The low-score Human Review path is verified for that execution, not a routing defect. Shortlist and Maybe remain unverified, and the execution does not prove Supabase integration.

The earlier contract recorded Human Review `gid=128551382`; the current export contains cached tab `Human Review`, `gid=167411319`, while Talent Pool is cached as `Sheet1`, gid `0`. The current export value is recorded as evidence only. The live/approved test spreadsheet must resolve the discrepancy; no live value is guessed.

## 3. Processing jobs

### 3.1 Approved schema and stored states

Use the approved `processing_jobs` fields: `id`, `job_type`, `application_id`, nullable `cv_version_id`, nullable `assessment_id`, `status`, `priority`, `attempt_count`, `max_attempts`, `available_at`, `locked_at`, `locked_by`, `lease_expires_at`, unique `idempotency_key`, nullable `last_error_code`, nullable `last_error_summary`, and timestamps.

`job_type` is `extract_cv` or `assess_application`. Approved stored states are exactly:

`queued`, `processing`, `completed`, `retry_wait`, `needs_manual_review`, `failed`.

The prior generic names `task_type`, `succeeded`, and `retrying` are not stored values. Dashboard labels may say “Succeeded” or “Retry scheduled” but must not be written into `status`.

### 3.2 Proposed schema amendments

The following are proposals, not approved existing columns:

- `job_version_id uuid NOT NULL REFERENCES job_versions(id)` for assessment jobs, with a check requiring it for `assess_application`.
- `claim_generation bigint NOT NULL DEFAULT 0`, incremented on every claim and recovery.

An optional per-claim token may be proposed if required by the RPC design. Preserve the approved unique idempotency key, foreign keys, status values, indexes, and three-attempt default.

### 3.3 Claiming, recovery, and fencing

The claim RPC atomically selects eligible `queued` or `retry_wait` rows using `FOR UPDATE SKIP LOCKED`, sets `processing`, increments `attempt_count` and `claim_generation`, sets worker and lease fields, and returns the claim tuple.

Every worker mutation, assessment persistence operation, and creation of a side-effect task must verify job ID, `status='processing'`, worker identity, returned claim generation, and an unexpired lease in the same database operation. A zero-row result means the worker lost ownership; it must stop and must not retry the side effect under that claim.

Expired-lease recovery is an atomic RPC limited to `status='processing' AND lease_expires_at <= now()`. It locks the row, increments `claim_generation` to invalidate the old worker, clears old worker/lease fields, and then:

- sets `status='retry_wait'` and a configured future `available_at` when `attempt_count < max_attempts`;
- sets `status='needs_manual_review'` with a sanitized lease-expiry error when attempts are exhausted.

A new worker must claim the new generation. The expired worker cannot persist results, update state, or create sync/email side effects. Database fencing cannot cancel a request already accepted or still in flight at an external provider; that distinction is explicit in the email reconciliation rules below.

Terminal processing-job states are `completed`, `needs_manual_review`, and `failed`. `retry_wait` is non-terminal.

## 4. Input, CV, and job-version contract

n8n claims a job ID and retrieves authoritative application, candidate, CV version/object path, explicit job version, criteria, thresholds, answers, source, and lawful-basis metadata from Supabase. It validates all relationships before processing and sends Gemini only necessary evidence.

CV access uses short-lived signed access or a secured server-side API. Validate PDF/DOCX type and size, detect empty/corrupt/encrypted/unusable extraction, preserve the original, restrict extracted text, and route extraction failures to manual review. OCR is not assumed until verified.

Production must remove the exported hardcoded job description. Retrieve the immutable job version, criteria, weights, evidence expectations, and thresholds; historical assessments retain their exact version.

## 5. Assessment schema, evidence, and deterministic calculation

### 5.1 Provider payload

The proposed provider payload is:

```json
{
  "schema_version": "1.4",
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

`provider_overall_score` and `provider_recommendation` are optional advisory Gemini values. Omission is valid and never becomes zero. Required fields are `schema_version`, `criteria`, `strengths`, `gaps`, `missing_information`, and `summary`. Criterion scores are nullable numeric values from 0–100 inclusive; fractional values are allowed. Null means insufficient evidence, not zero or a confirmed gap. Reject malformed JSON, wrong types, invalid enums, out-of-range scores, duplicate/unknown criteria, and inconsistent evidence flags.

### 5.2 Valid criteria configuration

Before automatic scoring, the published job version must have criteria with valid non-negative weights and a total weight greater than zero. The criteria and weights must resolve from the immutable job version; otherwise automatic scoring and Shortlist eligibility are disabled. No default weight or threshold may be invented.

### 5.3 Weighted score and evidence coverage

Let `W_total` be the sum of all valid criterion weights. Let `W_supported` be the sum of weights for criteria with sufficient evidence and numeric scores.

`evidence_coverage_percent = round(100 × W_supported / W_total, 2)`.

The score is calculated separately:

`calculated_overall_score = round(sum(score_i × weight_i for numeric scores) / sum(weight_i for numeric scores), 2)`.

Missing optional evidence lowers coverage and may reduce the score denominator, but never contributes a zero or confirmed gap. Missing required evidence lowers coverage, sets `requires_human_review=true`, and remains in `missing_information`; it never becomes a zero or confirmed gap. If no criteria are numerically scored, calculated score is null.

The approved schema defines weights but no evidence threshold. Proposed amendment: add immutable `job_versions.min_evidence_coverage_percent numeric(5,2)`, constrained to 0–100, and snapshot it into the assessment. An explicitly approved implementation-level configuration may be used instead, but it must be resolved and documented before processing; no default may be invented.

Automatic Shortlist is disabled when the minimum coverage threshold is missing, null, invalid, outside 0–100, or not resolved from an approved job-version or explicitly approved implementation configuration. In those cases set `requires_human_review=true`, preserve valid score and coverage values, and require authorized configuration correction or recruiter review. Never substitute zero or 100.

When the threshold is valid but coverage is below it, set `requires_human_review=true` and cap the deterministic recommendation at `maybe`. A required criterion with insufficient evidence also prevents Shortlist. If no score is calculable, use `maybe` with null score and human review. Missing evidence is never automatic rejection.

An incomplete assessment must visibly expose coverage, threshold, and review flags; it must not appear fully reliable or eligible for automatic Shortlist.

### 5.4 Provider/calculated disagreement

The server-calculated score and recommendation are authoritative. Persist provider and calculated values separately. If either Gemini `provider_overall_score` or `provider_recommendation` disagrees with the server result:

- preserve both values;
- keep `calculated_overall_score` authoritative;
- set `requires_human_review=true`;
- prevent automatic Shortlist;
- record a disagreement flag plus calculation/schema version; and
- require recruiter review before the assessment is treated as Shortlist-eligible.

This applies even when coverage and thresholds are otherwise valid. The deterministic recommendation uses threshold snapshots: score ≥ shortlist minimum → `shortlist`; otherwise score ≥ maybe minimum → `maybe`; otherwise `review_for_rejection`, subject to the coverage, required-evidence, configuration, and disagreement gates.

### 5.5 Persisted assessment naming

The approved `assessments.score` column currently exists and is the authoritative calculated score until an approved schema amendment says otherwise. It must never contain the provider score. Proposed clarity amendment: add nullable `provider_overall_score numeric(5,2)` and explicit `calculated_overall_score numeric(5,2)` with a migration/compatibility plan for `score`. Provider values may meanwhile remain in validated restricted `raw_output` under the unambiguous `provider_overall_score` name.

Persist coverage, minimum threshold, review flags, disagreement flag, and calculation/schema versions in approved assessment JSON or proposed explicit columns; all proposed columns require approval. Reassessment creates a new immutable row. AI never updates recruitment status.

## 6. Google Sheets synchronization

### 6.1 Approved task model and proposed additions

Approved `integration_sync_tasks` fields are `id`, `integration_key`, `entity_type`, `entity_id`, `destination_key`, `payload`, `status`, `attempt_count`, `next_attempt_at`, `last_error`, `synced_at`, and timestamps. Approved states are `queued`, `processing`, `synced`, and `failed`.

Proposed additions are unique `idempotency_key` and `destination_row_key`, with uniqueness on `(integration_key, destination_key, destination_row_key)`. These are not existing approved columns.

### 6.2 Destination identity and legacy rows

Every managed destination must have an explicit `application_id` column containing the stable Supabase application UUID. This is a proposed destination-schema requirement; the export is not assumed to support it or upsert behavior. The row key is `application_id`, never a mutable name or email.

Inspect actual live/test headers before selecting any matching strategy. Do not assume application reference, job ID, email, or any other field exists. Legacy rows without `application_id` may be matched only when verified available fields establish one unambiguous application match. Candidate email alone is prohibited. Do not assign an ID when evidence is ambiguous.

If sufficient identifying fields are unavailable, route the row to manual reconciliation, preserve it unchanged, and do not append a replacement row automatically. Ambiguous or duplicate legacy rows must be recorded for operator review; no silent deletion. Once an operator identifies the canonical row, assign the application ID through the approved reconciliation process and preserve duplicate references until authorized archival/removal.

### 6.3 Serialization and uncertain Sheets outcomes

Use a per-application/destination database lock or equivalent unique task claim so only one task for `(integration_key, destination_key, application_id)` processes at a time. After timeout or uncertain API outcome, search by verified `application_id` and intended payload/version before any write. If the row is found, mark `synced`; if absent, perform one controlled write under the lock. If the destination cannot reliably locate a row, set `failed` and require operator reconciliation rather than risking a duplicate.

The export maps name, years of experience, software, sector, score, strength, gaps, recommendation, email, and date_added. It caches Talent Pool `Sheet1`/gid `0` and Human Review `Human Review`/gid `167411319`; the earlier `128551382` remains unresolved against live configuration. Shortlist/Maybe → Talent Pool and Review/fallback → Human Review remain proposed; only low-score Human Review execution is verified.

## 7. Email tasks, retries, and reconciliation

### 7.1 Approved schema and states

Approved `email_tasks` fields are `id`, `application_id`, `recipient_email`, `template_key`, `template_version`, `subject`, `rendered_payload`, `status`, `requires_approval`, `approved_by`, `approved_at`, `provider`, `provider_message_id`, `attempt_count`, `last_error`, and timestamps.

Approved stored states remain exactly `queued`, `processing`, `sent`, `failed`, `awaiting_approval`, and `cancelled`. No new stored state is introduced by this contract.

Proposed amendments, not existing fields, are a unique `idempotency_key`, claim fields (`locked_by`, `locked_at`, `lease_expires_at`, `claim_generation`), and either `next_attempt_at` or an equivalent RPC-level retry schedule. A proposed durable reconciliation mechanism is an `email_delivery_reconciliations` table with unique `email_task_id`, `status` (`held`, `confirmed_sent`, `confirmed_not_sent`, `unresolved`), provider lookup metadata, operator decision, and timestamps, plus an `outcome_uncertain`/hold flag on the email task or an equivalent guarded RPC predicate. These proposals require schema approval.

### 7.2 Approval and guarded claiming

Confirmation may use `requires_approval=false`: `queued` → `processing` → `sent` or `failed`.

Screening questions and rejection/outcome messages begin `awaiting_approval` with `requires_approval=true`. An authorized approval RPC must atomically verify task ID, status, approval requirement, actor authorization, and absence of cancellation, then set `approved_by`, `approved_at`, and `queued`. Cancellation atomically sets `cancelled`. Unapproved or cancelled tasks cannot be claimed.

The send-claim RPC atomically locks an eligible `queued` row, verifies approval, assigns worker/lease/generation fields or their approved RPC equivalent, and sets `processing`. Two workers cannot claim the same task. Every send completion/failure update repeats the ownership and generation checks.

### 7.3 Exact retry transitions

A known transient provider failure is not an uncertain outcome. Under a bounded policy, the worker persists the sanitized error and increments `attempt_count`. If `attempt_count < max_attempts`, the task remains in the approved `failed` state with proposed `next_attempt_at` set to a future time, or is governed by an approved RPC-level schedule if that field is not added. When eligible, a guarded retry RPC verifies the task is still approved, not cancelled, not held for reconciliation, and below the attempt limit, then changes `failed` → `processing` atomically for a new claim. It must not bypass `awaiting_approval`.

When attempts are exhausted, the task remains terminal `failed` and requires authorized operator action. The retry count, maximum, and backoff are configurable implementation values and must not be invented from provider limits.

### 7.4 Uncertain provider outcome and lease-expiry race

For the sequence claim → ownership/approval verification → provider submission → timeout or lease loss while the request may be in flight:

1. The worker must persist an explicitly proposed durable hold/reconciliation record before relinquishing control where possible. The record marks the outcome `held`/uncertain and prevents another worker from claiming or sending the task.
2. The task must not be blindly reclaimed or resent. Lease expiry does not authorize another send while the outcome is uncertain.
3. If provider-side idempotency or message lookup exists, verify that capability before relying on it; do not assume Gmail supports an application-level idempotency key merely because the contract stores one.
4. If reliable provider reconciliation is unavailable, retain the hold for authorized operator resolution.
5. Operator resolution must distinguish `confirmed_sent`, `confirmed_not_sent`, and `unresolved`. Confirmed sent moves the task to `sent`; confirmed not sent clears the hold and permits a new guarded send only if approval remains valid; unresolved keeps the hold and prohibits sending.

Database claim-generation fencing prevents stale database writes and state changes. It cannot retract an email request already accepted or still processing at an external provider. Provider request cancellation must not be assumed.

## 8. Security, errors, and implementation sequence

Use narrowly scoped RPCs for job claim/recovery, guarded assessment persistence, sync creation/reconciliation, email approval, retry, claim, and outcome resolution. Enforce RLS/authorization, relationship checks, idempotency, lease/generation ownership, and audit history server-side. Never log CV text, credentials, signed URLs, or unnecessary PII. Supabase remains authoritative on all integration failures.

Implementation sequence: verify live Sheets headers and identity support; resolve the Human Review gid; approve schema/RPC amendments; validate criteria weights, coverage configuration, and deterministic scoring; correct recipients and screening approval; implement fenced processing/recovery; implement idempotent Sheets reconciliation; implement guarded email approval/retry/reconciliation; then run end-to-end tests. Do not modify the original workflow.

## 9. Acceptance tests

### Scoring and coverage

- Invalid/missing threshold or invalid/zero-total weights disable automatic Shortlist without substituting zero or 100.
- Valid score and coverage are preserved where calculable.
- Missing optional/required evidence is not a zero or confirmed gap.
- Coverage below minimum or required-evidence gaps visibly require review.
- Provider score/recommendation disagreement preserves both values, sets human review, blocks Shortlist, and records calculation/schema versions.

### Processing jobs

- Concurrent claims are mutually exclusive.
- Expired processing atomically increments generation and becomes `retry_wait` when attempts remain or `needs_manual_review` when exhausted.
- The expired worker cannot persist results, update state, or create side effects.

### Sheets

- Managed rows contain verified stable `application_id`.
- Legacy rows are matched only using verified sufficient fields and unambiguous evidence.
- Ambiguous/unidentifiable rows go to manual reconciliation without automatic assignment or duplicate append.
- Concurrent updates serialize; uncertain outcomes reconcile before retry.

### Email

- Only authorized atomic approval queues approval-required messages.
- Known transient failures retry through approved `failed` state plus proposed schedule/RPC, without bypassing approval.
- Exhausted attempts remain failed.
- Uncertain outcomes are durably held; lease expiry never blindly resends; operator resolution distinguishes sent, not sent, and unresolved.
- Two workers cannot send one task concurrently.

### General

Valid CV applications use correct versions, create one immutable assessment, keep recruitment status separate, preserve reassessment history, and keep secrets and full CV data out of logs and Sheets.

## 10. Outstanding verification items and guardrails

Do not invent live spreadsheet IDs/tabs/headers or the Human Review gid; provider idempotency/lookup or cancellation capabilities; n8n/Gemini/Gmail limits; extraction/OCR method; notification recipients/templates; final coverage threshold; schema amendments/RPC signatures; or lease/backoff values.

Do not modify v1.3, v1.2, approved planning documents, source code, or n8n workflows for this documentation task. Treat every field/table/RPC described as proposed unless explicitly identified as approved existing schema. Keep Supabase authoritative, do not let AI change recruitment status or send rejection communications, and stop to report any live discrepancy before changing architecture.

---

**Document status:** Proposed integration contract v1.4. Approval is required before implementation. v1.3, v1.2, and all approved planning documents remain unchanged. Live provider configuration and full end-to-end behavior remain to be verified.
