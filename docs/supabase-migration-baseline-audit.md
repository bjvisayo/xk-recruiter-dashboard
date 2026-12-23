# Supabase Migration Baseline Audit

**Project:** `sneqpeewkgtfaufkisox`  
**Audit scope:** local migrations `0001` through `0017` only  
**Excluded:** `0018_application_deletion_workflow.sql`  
**Method:** repository-only, read-only inspection

## Executive conclusion

The local migrations `0001`–`0017` are internally ordered and appear to describe
the repository's intended database evolution. The application code is compatible
with the later override API: `src/server/applications/actions.ts` calls
`create_assessment_override` with five arguments, including
`p_idempotency_key`.

It is **not safe to baseline `0001`–`0017` as already applied** based on the
available repository evidence. The audit found no executed production catalog
snapshot, migration ledger, `pg_dump`, or other authoritative record proving that
the live project contains the objects, constraints, function signatures, grants,
triggers, and extensions defined by these migrations. The repository's production
preflight SQL explicitly states that it asserts no production state and has not
been executed as part of this audit. A blank remote migration-history display is
therefore inconclusive: it does not establish that the database is empty or that
any migration is absent.

The correct status for live-schema reflection is **UNVERIFIED** for every
migration. This does not mean the migrations are absent; it means the repository
cannot prove their presence in the live database.

## Evidence reviewed and limitations

Inspected:

- Every SQL file in `supabase/migrations` numbered `0001`–`0017`.
- `docs/XK_Recruiter_Dashboard_System_Architecture_Database_Schema_v1.0.md`.
- `docs/XK_Recruiter_Dashboard_Detailed_Implementation_Plan_v1.0.md`.
- The archived Migration 0009 preflight report and n8n integration contract.
- `docs/application-deletion-m0-production-preflight.sql` and the application-
  deletion architecture documents, without executing any SQL.
- Relevant application code under `src/server`, especially authentication,
  dashboard reads, integration-source reads, and assessment override actions.

Important limitations:

- The archived Migration 0009 preflight report is a repository/design review,
  not a live catalog inspection. It says its scope was migrations `0001`–`0008`
  and that migration `0009` was not implemented at the time of that report.
- The current production-preflight SQL says: “No production state is asserted
  by this file.” It is a future inspection script, not evidence of current
  production state.
- Documentation describes intended or reviewed schema contracts. It cannot prove
  that manually executed SQL in Supabase exactly matched the checked-in files.
- No Supabase SQL, `supabase db push`, `supabase migration repair`, or database
  object mutation was performed.

## Migration-by-migration summary

| Migration | Local definition | Dependencies / ordering | Live reflection |
|---|---|---|---|
| `0001` | Foundation objects: `reference_counters`, `set_updated_at`, reference-number allocation helpers, and job/application reference generators. Privileges are revoked from broad roles. | Root migration; later tables and functions use its helpers. | **UNVERIFIED** — no live catalog or function-definition evidence. |
| `0002` | `profiles` and singleton `agency_settings`, indexes, timestamp triggers, role/profile constraints, and restrictive grants. | Depends on `0001` helpers; referenced by later authorization functions and foreign keys. | **UNVERIFIED** — architecture documentation describes these objects, but does not prove live parity. |
| `0003` | `jobs`, `job_versions`, `job_criteria`, `job_questions`, publication/current-version guards, publication RPC, indexes, triggers, and grants. | Depends on profiles and foundation helpers; parent job/version relationships are prerequisites for applications. | **UNVERIFIED**. |
| `0004` | `candidates`, `applications`, application/job-version validation, application creation RPC, indexes, triggers, and grants. | Depends on jobs/version objects, profiles, and reference generators. | **UNVERIFIED**. |
| `0005` | `cv_versions`, `application_answers`, `consent_records`, current-CV uniqueness, validation/immutability triggers, write RPCs, and grants. | Depends on candidates, applications, jobs/questions, and foundation timestamp/reference behavior. | **UNVERIFIED**. |
| `0006` | `assessments`, `assessment_overrides`, assessment numbering and lifecycle safeguards, result persistence/transition RPCs, the original four-argument override RPC, triggers, and grants. | Depends on CV/application/job/profile objects. `0013`, `0016`, and `0017` modify the override function created here. | **UNVERIFIED**. |
| `0007` | `application_status_history`, `assignment_history`, `activity_logs`, append-only guards, history/audit helper functions, status/assignment RPCs, indexes, and grants. | Depends on applications and profiles; later integration migration extends the activity-log action boundary. | **UNVERIFIED**. |
| `0008` | Durable `processing_jobs` queue, unique idempotency index, claim/lease/recovery/retry functions, timestamp trigger, indexes, and restrictive grants. | Depends on applications, CV versions, assessments, and profiles; intentionally separate from integration synchronization. | **UNVERIFIED**. |
| `0009` | Integration destination/task/attempt/reconciliation model, validation and audit helpers, request/approval/worker/reconciliation RPCs, activity-log constraint change, `pg_cron` extension request, RLS enablement, and grants. | Depends on applications, profiles, `activity_logs`, and the processing/lease design from `0008`; must be applied after the approved integration contract. | **UNVERIFIED** — repository docs describe the design, but do not prove live installation, extension availability, or grants. |
| `0010` | `email_tasks` and `email_dispatch_intents`, uniqueness/indexes, immutable intent guards, create/approve/cancel/claim/dispatch/retry/recovery/reconciliation RPCs, RLS enablement, and grants. | Depends on applications, profiles, and the trusted-server pattern; follows the integration/queue foundation. | **UNVERIFIED**. |
| `0011` | `read_profile_for_auth_user(uuid)`, the narrow trusted application-server profile lookup RPC, with service-role execution only. | Depends on `profiles` from `0002`; required by the current server authentication path. | **UNVERIFIED** — application usage is evidence of an expected contract, not proof of the live function. |
| `0012` | Dashboard read RPCs for metrics, jobs, applications, application detail, and active recruiters; no direct table grants. | Depends on all read-side tables and profile authorization established earlier. `0014` and `0015` replace the application-detail projection. | **UNVERIFIED** — the application calls several of these RPCs, but that does not prove deployed definitions match. |
| `0013` | Replaces/securitizes the four-argument `create_assessment_override`; validates active actor/role and preserves service-role-only execution. | Depends on the override table/function from `0006` and profile authorization. Must precede `0016`. | **UNVERIFIED**. |
| `0014` | Drops and recreates `read_dashboard_application(uuid, uuid)` to extend the assessment/history return projection, preserving metadata and grants. | Depends on `0012`'s function signature and all assessment/history/override tables. Must precede the compatible replacement in `0015`. | **UNVERIFIED**. |
| `0015` | Replaces the same application-detail read RPC to add scoped assignment-history profile identities and related assessment/override projection data. | Depends on `0014`'s return shape and `profiles`, assignment history, assessments, and overrides. | **UNVERIFIED**. |
| `0016` | Adds non-null UUID `assessment_overrides.idempotency_key` with a unique constraint; replaces the override RPC with a five-argument idempotent implementation that safely replays exact requests and rejects key misuse; grants only the five-argument signature. | Depends on the table/function from `0006`/`0013`, and on profile, application, and assessment relationships. Must precede removal of the old signature. | **UNVERIFIED** — the application code uses the five-argument contract, but no live function/column/constraint inspection was performed. |
| `0017` | Drops `create_assessment_override(uuid, text, text, uuid)`, the legacy non-idempotent four-argument overload. | Depends on `0016` and an externally verified compatibility period in which all application instances use the five-argument RPC. | **UNVERIFIED** — source code has no observed four-argument call, but source inspection cannot prove that all deployed instances, workers, or external callers have migrated, nor that the overload is absent from production. |

## Dependencies and ordering findings

The chain is materially sequential rather than a set of independent scripts:

```text
0001 foundation
  -> 0002 profiles/agency
  -> 0003 jobs/versions
  -> 0004 candidates/applications
  -> 0005 CV/answers/consent
  -> 0006 assessments/overrides
  -> 0007 history/audit
  -> 0008 processing queue
  -> 0009 integration sync
  -> 0010 email tasks
  -> 0011 auth lookup
  -> 0012 dashboard reads
  -> 0013 secure override RPC
  -> 0014 application-detail projection
  -> 0015 assignment-history identities
  -> 0016 idempotent override RPC
  -> 0017 legacy override overload removal
```

The most important ordering constraints are:

1. `0001` must precede every use of timestamp and reference-number helpers.
2. `0002` must precede profile foreign keys and actor/role checks.
3. `0003`–`0005` establish the job, application, CV, answer, and consent graph
   required by `0006`.
4. `0006` must precede `0007`/`0008` and all later assessment functions.
5. `0007` must precede `0009`, because `0009` changes the activity-log action
   constraint and writes integration audit records.
6. `0012` must precede `0014` and `0015`, both of which alter the
   `read_dashboard_application` projection.
7. `0013` must precede `0016`; `0016` must precede `0017`.
8. `0017` has a deployment compatibility precondition not enforceable by SQL:
   every application instance and any external caller must have stopped using
   the four-argument overload.

## Migration 0016 and 0017 audit

### `0016_assessment_override_idempotency.sql`

Local evidence shows a complete idempotency change, not merely a column addition:

- `assessment_overrides.idempotency_key` is added as `uuid NOT NULL` with a
  generated UUID default.
- A unique constraint named
  `assessment_overrides_idempotency_key_key` is added.
- The function signature changes from four arguments to five, adding
  `p_idempotency_key uuid`.
- Existing-key replay returns the existing row only when actor, assessment,
  application, decision, and reason match; mismatches fail.
- A concurrent insert is handled with `ON CONFLICT (idempotency_key) DO NOTHING`
  followed by exact-row validation.
- The five-argument overload is granted to `service_role`; the migration does
  not itself drop the old four-argument overload.

The application action validates a UUID request key and calls the five-argument
RPC. This is strong evidence that the checked-in application expects `0016`'s
contract. It is not evidence that the live database has the column, unique
constraint, or function body.

### `0017_remove_legacy_assessment_override_rpc.sql`

The local migration is a single destructive catalog operation:

```sql
DROP FUNCTION public.create_assessment_override(uuid, text, text, uuid);
```

Its own comment requires the five-argument implementation from `0016` and a
verified compatibility period first. The repository shows no four-argument call
in the inspected application code, but that does not cover old deployed bundles,
background workers, scripts, n8n workflows, or other clients. Therefore:

- The existence of the legacy overload in production is **UNVERIFIED**.
- Its removal in production is **UNVERIFIED**.
- The safety of applying/baselining `0017` cannot be established from source code
  alone.

## Differences, missing objects, conflicts, and duplicates

### Differences or possible differences

- The architecture and implementation documents are design/history material, not
  a production snapshot. They contain broad statements such as “do not make
  undocumented production schema changes manually,” but cannot establish that
  the manual SQL applied to Supabase matches these files byte-for-byte.
- The archived Migration 0009 preflight report predates the current local
  `0009` file and explicitly says its inspected scope stopped at `0008`.
  It must not be used as proof that current production has or lacks `0009`.
- The current production-preflight SQL identifies the objects and columns that
  should be checked, but its comments state that it makes no production-state
  assertion. Its expected-object lists are inspection targets, not observed
  results.
- The current source expects the five-argument idempotent override API. This is
  a source/schema contract difference from any live database that still exposes
  only the old four-argument function, but the live side is **UNVERIFIED**.

### Missing objects

No live object can be safely classified as missing from repository evidence.
The following are therefore **UNVERIFIED**, not confirmed missing: every table,
constraint, index, trigger, function overload, grant, RLS setting, and extension
defined by `0001`–`0017`.

### Conflicting or duplicated objects

No live conflict or duplicate can be confirmed. The highest-risk possible
conflict is duplicate function overload state around
`create_assessment_override`:

- expected after `0016` and before `0017`: both four- and five-argument
  signatures may temporarily exist;
- expected after `0017`: only the five-argument signature should remain;
- live state: **UNVERIFIED**.

Other possible drift includes manually recreated functions with the same
signature but different bodies, missing grants, altered constraints, absent
triggers, or extension/RLS differences. These cannot be distinguished from the
repository.

## Baseline decision

**Decision: NOT SAFE TO BASELINE `0001`–`0017` as already applied yet.**

Before baselining, an authorized read-only production inspection must verify at
least:

1. The authoritative migration ledger state, including whether entries were
   deliberately omitted because SQL was applied manually. The ledger alone is
   not enough to prove schema state.
2. All tables, columns, data types, defaults, primary/foreign keys, unique and
   check constraints, indexes, triggers, and RLS enablement/policies defined by
   `0001`–`0017`.
3. All function signatures and definitions, especially the drop/recreate chain
   in `0012`, `0014`, and `0015`, and the four-/five-argument override functions
   in `0013`, `0016`, and `0017`.
4. Function ownership, `SECURITY DEFINER` settings, `search_path`, and grants to
   `PUBLIC`, `anon`, `authenticated`, and `service_role`.
5. Whether the `pg_cron` dependency requested by `0009` exists and is configured
   as expected, without assuming that the migration's `CREATE EXTENSION IF NOT
   EXISTS` statement was ever run.
6. Whether production data satisfies the `0016` preconditions: no null
   idempotency keys and no duplicate values before treating the unique
   constraint as present or safe to add.
7. Whether every deployed application/worker/external caller uses the
   five-argument override RPC before accepting `0017` as applied.
8. Whether any manually applied SQL introduced extra objects or altered the
   expected definitions. Any unexplained drift must be recorded and resolved by
   a reviewed forward migration or an explicitly approved baseline procedure;
   local migration files must not be rewritten to conceal it.

## Recommended non-mutating next step

Have an authorized operator run a reviewed, read-only catalog and migration-
history export against project `sneqpeewkgtfaufkisox`, using the inspection
queries in `docs/application-deletion-m0-production-preflight.sql` as a starting
point and adding full `pg_get_functiondef`, privilege, constraint, index,
trigger, extension, and policy output for the `0001`–`0017` object set. Save the
output as an evidence artifact, compare it to the local migrations, and resolve
the `0016`/`0017` overload and compatibility questions before any baseline or
migration-history repair decision.

This next step is read-only and does not require `db push`, migration repair, or
any database-object change.

## Final summary

The local `0001`–`0017` chain is coherent and the source code expects the
idempotent override API from `0016`. The live reflection of every migration,
including the legacy RPC removal in `0017`, remains **UNVERIFIED** because the
repository contains no authoritative live-schema evidence. Baseline adoption is
therefore not yet safe; a read-only production catalog/function/grant comparison
and deployed-caller compatibility check must happen first.

No database or application changes were made. The excluded `0018` migration was
not used in the baseline audit.
