import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const migration = await readFile(new URL("../supabase/migrations/0016_assessment_override_idempotency.sql", import.meta.url), "utf8");
const contractMigration = await readFile(new URL("../supabase/migrations/0017_remove_legacy_assessment_override_rpc.sql", import.meta.url), "utf8");
const foundation = await readFile(new URL("../supabase/migrations/0006_assessments_and_overrides.sql", import.meta.url), "utf8");
const action = await readFile(new URL("../src/server/applications/actions.ts", import.meta.url), "utf8");
const component = await readFile(new URL("../src/components/applications/application-assessment-history.tsx", import.meta.url), "utf8");

test("idempotency is database-enforced without decision/reason uniqueness", () => {
  assert.match(migration, /ADD COLUMN idempotency_key uuid/);
  assert.match(migration, /UNIQUE \(idempotency_key\)/);
  assert.match(migration, /ON CONFLICT \(idempotency_key\) DO NOTHING/);
  assert.doesNotMatch(migration, /UNIQUE \([^)]*decision[^)]*reason|UNIQUE \([^)]*reason[^)]*decision/i);
});

test("0016 preserves the legacy RPC for compatibility and keeps both RPCs service-role-only", () => {
  assert.doesNotMatch(migration, /DROP FUNCTION public\.create_assessment_override\(uuid, text, text, uuid\)/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.create_assessment_override\([\s\S]*p_idempotency_key uuid/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.create_assessment_override\(uuid, text, text, uuid, uuid\)/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.create_assessment_override\(uuid, text, text, uuid, uuid\)[\s\S]*TO service_role/);
  assert.match(foundation, /REVOKE ALL ON FUNCTION public\.create_assessment_override\(\s*uuid,\s*text,\s*text,\s*uuid\s*\)[\s\S]*GRANT EXECUTE ON FUNCTION public\.create_assessment_override\(\s*uuid,\s*text,\s*text,\s*uuid\s*\)[\s\S]*TO service_role/);
});

test("0017 removes only the legacy four-argument RPC and leaves the new RPC untouched", () => {
  assert.match(contractMigration, /^DROP FUNCTION public\.create_assessment_override\(uuid, text, text, uuid\);\s*$/m);
  assert.doesNotMatch(contractMigration, /p_idempotency_key|ALTER TABLE|CREATE OR REPLACE FUNCTION|REVOKE ALL ON TABLE|DROP FUNCTION public\.create_assessment_override\(uuid, text, text, uuid, uuid\)/);
});

test("same-key retries return the original row and reject changed context", () => {
  assert.match(migration, /v_existing\.assessment_id IS DISTINCT FROM p_assessment_id/);
  assert.match(migration, /v_existing\.application_id IS DISTINCT FROM v_application_id/);
  assert.match(migration, /v_existing\.decision IS DISTINCT FROM p_decision/);
  assert.match(migration, /v_existing\.reason IS DISTINCT FROM p_reason/);
  assert.match(migration, /v_existing\.decided_by IS DISTINCT FROM p_actor_id/);
  assert.match(migration, /RETURN v_existing/);
});

test("existing-key replay precedes mutable assignment and eligibility checks", () => {
  const replayLookup = migration.indexOf("WHERE override.idempotency_key = p_idempotency_key;");
  const assignmentCheck = migration.indexOf("v_assigned_recruiter_id IS DISTINCT FROM p_actor_id");
  const eligibilityCheck = migration.indexOf("v_assessment_status IS NULL OR v_assessment_status NOT IN");
  assert.ok(replayLookup >= 0 && replayLookup < assignmentCheck);
  assert.ok(replayLookup < eligibilityCheck);
  assert.match(migration.slice(replayLookup), /v_existing\.decided_by IS DISTINCT FROM p_actor_id/);
  assert.match(migration.slice(replayLookup), /v_existing\.application_id IS DISTINCT FROM v_application_id/);
  assert.match(migration.slice(replayLookup), /RETURN v_existing/);
});

test("replay rejects another actor and mismatched assessment, decision, or reason", () => {
  const replayBlock = migration.slice(
    migration.indexOf("SELECT * INTO v_existing\n    FROM public.assessment_overrides"),
    migration.indexOf("-- Serialize with assignment changes"),
  );
  assert.match(replayBlock, /Assessment override request is not authorized/);
  for (const field of ["assessment_id", "application_id", "decision", "reason"]) {
    assert.match(replayBlock, new RegExp(`v_existing\\.${field} IS DISTINCT FROM`));
  }
  assert.match(replayBlock, /Assessment override request key is already used for a different submission/);
});

test("fresh submissions retain current authorization, eligibility, and concurrency safeguards", () => {
  const freshPath = migration.slice(migration.indexOf("-- Serialize with assignment changes"));
  assert.match(freshPath, /v_actor_role = 'recruiter'[\s\S]*v_assigned_recruiter_id IS DISTINCT FROM p_actor_id/);
  assert.match(freshPath, /v_assessment_status IS NULL OR v_assessment_status NOT IN/);
  assert.match(freshPath, /ON CONFLICT \(idempotency_key\) DO NOTHING/);
  assert.match(freshPath, /RETURN v_existing/);
});

test("new keys remain independent and existing authorization is preserved", () => {
  assert.match(migration, /p_idempotency_key uuid/);
  assert.match(migration, /Only active admins or recruiters may create overrides/);
  assert.match(migration, /v_actor_role = 'recruiter'/);
  assert.match(migration, /v_assigned_recruiter_id IS DISTINCT FROM p_actor_id/);
  assert.match(foundation, /Assessment overrides are append-only|assessment_overrides_prevent_change/);
});

test("server action and UI preserve the key on retry and rotate it after success/new assessment", () => {
  assert.match(action, /p_idempotency_key: requestKey/);
  assert.match(component, /name="requestKey"/);
  assert.match(component, /requestKeysRef = useRef\(new Map<string, string>\(\)\)/);
  assert.match(component, /onSubmit=\{\(event\) =>/);
  assert.match(component, /requestKeysRef\.current\.get\(assessmentId\) \?\? crypto\.randomUUID\(\)/);
  assert.match(component, /requestKeysRef\.current\.delete\(selectedAssessment\.id\)/);
});

test("migration backfills existing rows before making keys mandatory", () => {
  assert.match(migration, /ADD COLUMN idempotency_key uuid NOT NULL[\s\S]*DEFAULT pg_catalog\.gen_random_uuid\(\)/);
  assert.doesNotMatch(migration, /UPDATE public\.assessment_overrides/);
});
