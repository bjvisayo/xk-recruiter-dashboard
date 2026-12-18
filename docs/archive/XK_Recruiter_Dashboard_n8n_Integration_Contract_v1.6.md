# XK Recruiter Dashboard --- n8n Integration Contract

**Version:** 1.6  
**Status:** Proposed implementation contract --- approval required before implementation  
**Supersedes:** v1.5 only after explicit approval  
**Related documents:** PRD v1.0, TRD v1.0, System Architecture & Database Schema v1.0, Detailed Implementation Plan v1.0

## Change history

- **v1.6:** Distinguished the stable logical email identity from the unique dispatch-attempt identity; prohibited attempt reuse and concurrent attempts; and added explicit identity, uncertainty, confirmed-not-sent, and independent-audit acceptance tests.
- **v1.5:** Required a durable email dispatch-intent record to be created atomically before every external provider request; defined the database/RPC boundary, pre-submit crash handling, intent uniqueness, lease-race handling, and operator reconciliation.
- **v1.4:** Clarified invalid evidence-coverage configuration, provider/calculated disagreement, email retry scheduling, uncertain outcomes, and verified legacy Sheets matching.
- **v1.3:** Added evidence coverage, expired-lease recovery, explicit Sheets application identity, separated provider/calculated scores, and guarded email approval/sending.

This document remains proposed. It does not claim that the Supabase integration has been implemented or tested. It supersedes v1.5 only after explicit human approval.

## 1. Purpose and architectural decisions

This contract defines the integration between the Next.js/Supabase dashboard and n8n for CV extraction, Gemini assessment, validation, persistence, Google Sheets synchronization, and email tasks.

Supabase is the source of truth. Google Sheets and Gmail are secondary integrations. The dashboard owns public forms and authenticated recruiter actions. AI recommendations never change recruitment status or send rejection communications automatically. Reassessment creates a new immutable assessment. Credentials remain server-side. The original n8n workflow must not be modified.

## 2. Existing workflow evidence

The rechecked export is `C:\Users\BJ\Downloads\XK Recruiter (2).json`; `docs/reference/XK_Recruiter_Workflow_Export.json` is absent. The inactive `XK Recruiter` workflow accepts pasted CV text, adds a hardcoded BIM Lead specification, calls the exported `models/gemini-2.5-flash` model, parses output, and routes exact recommendations.

Shortlist connects to recruiter alert and Talent Pool; Maybe connects to Talent Pool and automatic screening questions; Review for rejection and fallback connect to Human Review. The recruiter alert currently uses the candidate email despite recruiter-facing content, and the Maybe screening email is automatic. Both require correction in a development workflow.

The supplied successful execution produced a **5/100** `Review for rejection` result. Only Human Review executed and persisted the candidate record; Talent Pool did not execute. The low-score Human Review path is verified for that execution, not a routing defect. Shortlist and Maybe remain unverified, and the execution does not prove Supabase integration.

The earlier contract recorded Human Review `gid=128551382`; the current export contains cached `Human Review`, `gid=167411319`, and Talent Pool `Sheet1`, gid `0`. The live/approved test spreadsheet must resolve the discrepancy; no live value is guessed.

## 3. Processing jobs

### 3.1 Approved schema and states

Use the approved `processing_jobs` fields: `id`, `job_type`, `application_id`, nullable `cv_version_id`, nullable `assessment_id`, `status`, `priority`, `attempt_count`, `max_attempts`, `available_at`, `locked_at`, `locked_by`, `lease_expires_at`, unique `idempotency_key`, nullable `last_error_code`, nullable `last_error_summary`, and timestamps. `job_type` is `extract_cv` or `assess_application`.

Approved stored states are exactly `queued`, `processing`, `completed`, `retry_wait`, `needs_manual_review`, and `failed`. Dashboard labels such as “Succeeded” or “Retry scheduled” must not be stored as state values.

### 3.2 Proposed amendments and fencing

Proposed, not approved existing, fields are `job_version_id uuid REFERENCES job_versions(id)` for assessment jobs and `claim_generation bigint DEFAULT 0`, incremented on every claim and recovery. Preserve the approved idempotency key, foreign keys, statuses, indexes, and three-attempt default.

The claim RPC uses `FOR UPDATE SKIP LOCKED`, atomically sets `processing`, increments attempt and generation, sets worker/lease fields, and returns the claim. Every worker mutation, result persistence, and side-effect creation verifies job ID, processing status, worker identity, generation, and unexpired lease in the same database operation.

Expired recovery is an atomic RPC limited to `status='processing' AND lease_expires_at <= now()`. It increments generation, clears old ownership, and sets `retry_wait` with future `available_at` when attempts remain, or `needs_manual_review` with a sanitized error when exhausted. The expired worker cannot persist, update state, or create side effects. Database fencing cannot cancel an external request already accepted or in flight.

## 4. Input, CV, and job versions

n8n claims a job and retrieves authoritative application, candidate, CV version/object path, explicit job version, criteria, thresholds, answers, source, and lawful-basis data. It validates relationships and sends Gemini only necessary evidence.

Use short-lived signed access or a secured server-side API for CVs. Validate PDF/DOCX type and size, detect unusable extraction, preserve originals, restrict extracted text, and route failures to manual review. Production must remove the exported hardcoded job description and use immutable job-version criteria, weights, evidence expectations, and thresholds.

## 5. Assessment and deterministic scoring

### 5.1 Provider payload

The proposed payload includes `schema_version`, nullable `provider_overall_score`, nullable `provider_recommendation`, candidate evidence, criteria with nullable 0–100 scores, evidence arrays, `evidence_sufficient`, strengths, gaps, missing information, and summary. Provider score/recommendation are optional advisory values; omission is not zero. Null criterion score means insufficient evidence, never zero or confirmed gap. Reject malformed JSON, wrong types, invalid enums, out-of-range scores, and unknown/duplicate criteria.

### 5.2 Weights, evidence coverage, and reliability

Before automatic scoring, published criteria must have valid non-negative weights and total weight greater than zero. Otherwise automatic scoring and Shortlist eligibility are disabled; no default weight is invented.

With `W_total` as all valid criterion weights and `W_supported` as weights for sufficiently evidenced numeric criteria:

`evidence_coverage_percent = round(100 × W_supported / W_total, 2)`.

`calculated_overall_score = round(sum(score_i × weight_i) / sum(weight_i for numeric scores), 2)`.

Missing optional or required evidence lowers coverage and is recorded in `missing_information`; it contributes neither zero nor a confirmed gap. Required missing evidence sets human review and prevents Shortlist. If no criterion is numerically scored, calculated score is null.

The approved schema has weights but no coverage-threshold field. Proposed amendment: immutable `job_versions.min_evidence_coverage_percent numeric(5,2)`, constrained 0–100, snapshotted into the assessment. An explicitly approved implementation configuration may be used instead, but it must be resolved and documented.

If the threshold is missing, null, invalid, outside 0–100, or unresolved from an approved source, set `requires_human_review=true`, preserve valid score/coverage, disable automatic Shortlist, and require configuration correction or recruiter review. Never substitute zero or 100. If valid but below minimum, cap recommendation at `maybe` and require review. Incomplete assessments must visibly show coverage, threshold, and review flags.

### 5.3 Provider/calculated disagreement

Persist provider and calculated values separately. If either provider score or recommendation disagrees with the server result, preserve both, keep `calculated_overall_score` authoritative, set human review, block automatic Shortlist, record disagreement plus calculation/schema versions, and require recruiter review before Shortlist eligibility. This gate applies even when coverage and thresholds are valid.

The approved `assessments.score` means the calculated score until an approved amendment adds explicit `calculated_overall_score` and nullable `provider_overall_score` columns. It must never contain the provider score. Provider metadata may remain in restricted validated `raw_output` under the unambiguous provider name.

## 6. Google Sheets synchronization

The approved `integration_sync_tasks` fields are `id`, `integration_key`, `entity_type`, `entity_id`, `destination_key`, `payload`, `status`, `attempt_count`, `next_attempt_at`, `last_error`, `synced_at`, and timestamps; approved states are `queued`, `processing`, `synced`, and `failed`.

Proposed amendments are unique `idempotency_key`, `destination_row_key`, and uniqueness on `(integration_key, destination_key, destination_row_key)`. Every managed destination must have an explicit `application_id` column containing the stable Supabase application UUID; the export is not assumed to support this or upsert behavior.

Inspect actual headers before matching. Do not assume application reference, job ID, email, or other fields exist. Never match by candidate email alone. Legacy rows without `application_id` may be matched only when verified fields establish one unambiguous application match. Ambiguous or insufficiently identified rows go to manual reconciliation unchanged; no ID assignment, silent deletion, replacement append, or duplicate append occurs. An operator may identify the canonical row through an approved process and preserve duplicate references until authorized archival/removal.

Per-application/destination updates serialize through a database lock or equivalent unique claim. After uncertain API outcomes, locate a row by verified `application_id` and payload/version before writing. If the destination cannot reliably locate a row, mark the task failed for operator reconciliation.

The export maps name, years of experience, software, sector, score, strength, gaps, recommendation, email, and date_added. It caches Talent Pool `Sheet1`/gid `0` and Human Review `Human Review`/gid `167411319`; earlier `128551382` remains unresolved. Shortlist/Maybe → Talent Pool and Review/fallback → Human Review remain proposed; only low-score Human Review execution is verified.

## 7. Email tasks and durable dispatch intent

### 7.1 Approved email schema and states

Approved `email_tasks` fields are `id`, `application_id`, `recipient_email`, `template_key`, `template_version`, `subject`, `rendered_payload`, `status`, `requires_approval`, `approved_by`, `approved_at`, `provider`, `provider_message_id`, `attempt_count`, `last_error`, and timestamps.

Approved stored states remain exactly `queued`, `processing`, `sent`, `failed`, `awaiting_approval`, and `cancelled`. No new email-task state is introduced.

Proposed amendments, not existing fields, are a unique logical email idempotency key, claim fields (`locked_by`, `locked_at`, `lease_expires_at`, `claim_generation`), retry scheduling (`next_attempt_at` or an approved RPC equivalent), and a durable dispatch-intent/reconciliation mechanism described below.

### 7.2 Approval and mandatory pre-dispatch sequence

Confirmation may use `requires_approval=false`: `queued` → `processing` → `sent` or `failed`. Screening questions and rejection/outcome messages begin `awaiting_approval`; an authorized approval RPC atomically verifies actor authorization, approval requirement, status, and cancellation, then records approval and moves the task to `queued`. Cancellation atomically moves it to `cancelled`. Unapproved or cancelled tasks cannot be claimed.

Every provider dispatch MUST follow this sequence:

1. Atomically claim the email task.
2. Verify task ownership, approval, cancellation status, eligibility, and claim generation.
3. Atomically create and commit a durable dispatch-intent record associated with the email task and its stable logical email identity.
4. Permit the external provider request only after successful persistence and commit of that intent.
5. Record the provider outcome against the same dispatch intent.
6. If the worker crashes, times out, or loses its lease after intent creation, hold the task for reconciliation; lease expiry never authorizes another send.
7. If the worker crashes after creating the intent but before submitting the provider request, reconcile the intent before another send is permitted.

No application-level check-then-insert sequence is sufficient. The database/RPC boundary must atomically lock and verify the eligible email task, approval/cancellation/ownership/generation predicates, and create the intent under the uniqueness constraints below in one transaction. That transaction must commit before n8n calls Gmail or another provider.

### 7.3 Logical email identity and dispatch-attempt identity

These are distinct identities:

- **Logical email identity:** one stable identity for the email task’s intended communication, for example a proposed `email_tasks.idempotency_key`. It is created once per email task, is unique, and never changes throughout that task’s lifecycle. Retries do not create a new logical email identity.
- **Dispatch-attempt identity:** a unique identity for each authorized external submission attempt, for example `email_dispatch_intents.id`. Every attempt gets a new immutable identity and audit record, even when it belongs to the same logical email.

Proposed database rules:

- `email_tasks.idempotency_key` is unique and identifies exactly one logical email task.
- `email_dispatch_intents.id` is the immutable primary key for one attempt.
- `email_dispatch_intents` has a unique `(email_task_id, dispatch_attempt_number)` and a unique `(email_task_id, attempt_idempotency_key)`; the attempt key must never be reused.
- A partial unique guard or equivalent RPC rule permits at most one active `created`, `submitted`, `uncertain`, or `held` attempt for a logical email task.
- An `uncertain` or `held` attempt blocks all new attempts, regardless of lease expiry.
- A new attempt is permitted only after an earlier attempt is `confirmed_not_sent` and a fresh guarded authorization rechecks approval, cancellation, ownership, eligibility, and attempt limits.

### 7.4 Proposed dispatch-intent mechanism

Propose a dedicated `email_dispatch_intents` table with `id`, `email_task_id`, `dispatch_attempt_number`, stable logical `email_idempotency_key`, unique `attempt_idempotency_key`, `status`, `claim_generation`, `provider`, nullable `provider_message_id`, `requested_at`, `outcome_at`, sanitized error/reconciliation metadata, and timestamps. Proposed intent statuses are not `email_tasks` states: `created`, `submitted`, `confirmed_sent`, `confirmed_not_sent`, `uncertain`, and `held`.

The atomic `create_email_dispatch_intent` RPC must lock the email task, verify ownership, approval, cancellation, eligibility, claim generation, and the stable logical identity, then create the new attempt in the same transaction. It must reject a duplicate logical identity, reused attempt identity, existing `uncertain`/`held` attempt, cancelled/unapproved task, stale claim, or concurrent active attempt. The transaction must commit before the external request. The provider request must use that committed attempt identity for outcome recording; provider idempotency support is not assumed.

After `confirmed_not_sent`, a new dispatch attempt receives a new attempt number, new attempt identity, and new immutable record. The logical email identity remains unchanged. The new attempt still requires fresh guarded authorization and cannot be created while any prior attempt is uncertain or held.

### 7.5 Retry and uncertain outcome

A known transient provider failure is not an uncertain outcome. Increment `attempt_count`, persist a sanitized error, and, when attempts remain, leave the approved email task in `failed` with proposed `next_attempt_at` or an approved RPC schedule. A guarded retry may move `failed` → `processing` only when approval remains valid, the task is not cancelled or held, and the maximum is not exhausted. It must create a new dispatch-attempt identity before another provider request; it must never reuse the previous attempt identity or bypass approval.

For timeout, crash, or lease loss after intent creation, the intent is `uncertain`/`held` and the email task cannot be reclaimed for sending. If the crash occurs before provider submission, the committed intent is still held and must be reconciled before any new request. Provider-side idempotency or message lookup must be verified before relying on it; Gmail capabilities are not assumed.

Operator resolution must distinguish:

- `confirmed_sent`: record provider details where available and transition `email_tasks` to `sent` through a guarded RPC;
- `confirmed_not_sent`: close the old attempt while preserving its immutable audit record, then permit a new attempt only after fresh guarded authorization rechecking approval, cancellation, ownership, eligibility, and limits;
- `unresolved`: retain the hold and prohibit every new attempt.

Claim-generation fencing prevents stale database writes, but cannot retract a request already accepted or still processing at an external provider. Provider request cancellation must not be assumed.

## 8. Security, implementation sequence, and acceptance

Use narrowly scoped RPCs for job claim/recovery, assessment persistence, sync reconciliation, email approval, dispatch-intent creation, retry, claim, outcome recording, and operator resolution. Enforce RLS/authorization, relationships, uniqueness, leases, generations, and active-attempt guards server-side. Never log CV text, credentials, signed URLs, or unnecessary PII.

Implementation sequence: verify live Sheets headers and identity support; resolve the Human Review gid; approve schema/RPC amendments; validate weights, coverage configuration, and deterministic scoring; correct recipients and screening approval; implement fenced processing/recovery; implement idempotent Sheets reconciliation; implement atomic email approval, logical identity, dispatch-attempt creation, provider dispatch, retry, and reconciliation; then run end-to-end tests. Do not modify the original workflow.

### Acceptance tests

#### Scoring and coverage

- Missing/invalid threshold or invalid/zero-total weights disable automatic Shortlist without substituting zero or 100.
- Valid score and coverage are preserved where calculable.
- Missing evidence is not zero or a confirmed gap.
- Coverage, required-evidence gaps, or provider/calculated disagreement visibly require review and block Shortlist.

#### Processing jobs

- Concurrent claims are exclusive.
- Expired processing atomically increments generation and becomes `retry_wait` or `needs_manual_review` according to attempts.
- The expired worker cannot persist, update state, or create side effects.

#### Sheets

- Managed rows contain verified stable `application_id`.
- Legacy matches use only verified sufficient fields and unambiguous evidence.
- Ambiguous rows go to manual reconciliation without automatic assignment or duplicate append.
- Concurrent and uncertain updates reconcile safely.

#### Email dispatch and reconciliation

- Approval-required tasks cannot be claimed before authorized atomic approval.
- No external provider request is made before the dispatch intent is atomically committed.
- Each email task has one stable logical email identity throughout its lifecycle.
- Two dispatch attempts for the same logical email have different dispatch-attempt identities and independently immutable audit records.
- A retry cannot reuse a previous dispatch-attempt identity.
- An uncertain or held attempt prevents creation or submission of every new attempt, including after lease expiry.
- Only confirmed-not-sent plus fresh guarded authorization permits a new attempt.
- A crash before provider submission still leaves a held intent requiring reconciliation.
- A crash, timeout, or lease loss after submission cannot authorize a blind resend.
- Known transient failures retry through approved `failed` state and a proposed schedule/RPC without bypassing approval.
- Confirmed sent, confirmed not sent, and unresolved operator outcomes behave distinctly.
- Two workers cannot send one logical email or one dispatch attempt concurrently.

#### General

Valid CV applications use correct versions, create one immutable assessment, keep recruitment status separate, preserve reassessment history, and keep secrets and full CV data out of logs and Sheets.

## 9. Outstanding verification and guardrails

Do not invent live spreadsheet IDs/tabs/headers or the Human Review gid; provider idempotency/lookup/cancellation capabilities; n8n/Gemini/Gmail limits; extraction/OCR method; notification recipients/templates; final coverage threshold; schema amendments/RPC signatures; or lease/backoff values.

Do not modify v1.5 or earlier documents, source code, approved planning documents, or n8n workflows for this documentation task. Treat every new field, table, intent status, and RPC mechanism as proposed unless explicitly identified as approved existing schema. Keep Supabase authoritative, never let AI change recruitment status or send rejection communications, and stop to report live discrepancies before changing architecture.

---

**Document status:** Proposed integration contract v1.6. Approval is required before implementation. v1.5 and earlier documents and all approved planning documents remain unchanged. Live provider configuration and full end-to-end behavior remain to be verified.
