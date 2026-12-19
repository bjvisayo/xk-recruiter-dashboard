import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const migration = await readFile(new URL("../supabase/migrations/0014_extend_application_assessment_history.sql", import.meta.url), "utf8");
const assignmentIdentityMigration = await readFile(new URL("../supabase/migrations/0015_assignment_history_identities.sql", import.meta.url), "utf8");
const types = await readFile(new URL("../src/lib/applications/types.ts", import.meta.url), "utf8");
const queries = await readFile(new URL("../src/server/applications/queries.ts", import.meta.url), "utf8");
const previousMigration = await readFile(new URL("../supabase/migrations/0012_dashboard_metrics_and_read_rpcs.sql", import.meta.url), "utf8");

test("assessment history supports multiple assessments and nested overrides", () => {
  assert.match(types, /AssessmentHistoryEntry/);
  assert.match(types, /AssessmentOverride/);
  assert.match(types, /assessment_history: AssessmentHistoryEntry\[\]/);
  assert.match(queries, /item\.overrides\.map\(\(override\) => parseAssessmentOverride\(override, assessmentId, expectedApplicationId\)\)/);
  assert.match(migration, /'overrides', COALESCE/);
  assert.match(migration, /'\[\]'::jsonb/);
});

test("assessment and override projections use deterministic descending ordering", () => {
  assert.match(migration, /assessment_row\.created_at DESC, assessment_row\.id DESC/);
  assert.match(migration, /override\.created_at DESC, override\.id DESC/);
});

test("projection exposes only the approved review fields", () => {
  for (const field of ["id", "application_id", "cv_version_id", "job_version_id", "assessment_number", "status", "provider", "model_name", "calculated_overall_score", "ai_recommendation", "requires_human_review", "provider_calculated_disagreement", "started_at", "completed_at", "created_at"]) {
    assert.match(migration, new RegExp(`'${field}',`));
  }
  for (const field of ["raw_output", "disagreement_details", "criterion_results"]) assert.doesNotMatch(migration, new RegExp(`'${field}',`));
  assert.doesNotMatch(migration, /'email', staff\./);
});

test("parser requires arrays, validates UUIDs, timestamps, numbers, and optional values", () => {
  assert.match(queries, /UUID_PATTERN/);
  assert.match(queries, /application_id: requiredUuid\(value\.application_id\)/);
  assert.match(queries, /candidate_id: requiredUuid\(value\.candidate_id\)/);
  assert.match(queries, /job_id: requiredUuid\(value\.job_id\)/);
  assert.match(queries, /assigned_recruiter_id: value\.assigned_recruiter_id == null \? null : requiredUuid\(value\.assigned_recruiter_id\)/);
  assert.match(queries, /requiredUuid\(item\.id\)/);
  assert.match(queries, /requiredTimestamp\(item\.created_at\)/);
  assert.match(queries, /numberValue\(item\.assessment_number\)/);
  assert.match(queries, /if \(!isRecord\(item\) \|\| !Array\.isArray\(item\.overrides\)\)/);
  assert.match(queries, /nullableTimestamp\(item\.started_at\)/);
  assert.match(queries, /nullableTimestamp\(item\.completed_at\)/);
});

test("parser enforces assessment and override application relationships", () => {
  assert.match(queries, /parseAssessmentHistory\(value: unknown, expectedApplicationId: string\)/);
  assert.match(queries, /if \(applicationId !== expectedApplicationId\) throw new Error\(APPLICATIONS_ERROR\)/);
  assert.match(queries, /parseAssessmentOverride\(value: unknown, expectedAssessmentId: string, expectedApplicationId: string\)/);
  assert.match(queries, /if \(assessmentId !== expectedAssessmentId \|\| applicationId !== expectedApplicationId\) throw new Error\(APPLICATIONS_ERROR\)/);
  assert.match(queries, /parseAssessmentHistory\(value\.assessment_history, applicationId\)/);
  assert.match(queries, /parseAssessmentOverride\(override, assessmentId, expectedApplicationId\)/);
});

test("existing detail fields and authorization/grants remain intact", () => {
  for (const field of ["application_id", "application_ref", "status_history", "assignment_history", "latest_assessment"]) assert.match(migration, new RegExp(`\\b${field}\\b`));
  assert.match(migration, /v_actor_role = 'admin' OR a\.assigned_recruiter_id = p_actor_profile_id/);
  assert.match(migration, /v_actor_active IS DISTINCT FROM true/);
  assert.match(migration, /SECURITY DEFINER/);
  assert.match(migration, /SET search_path = ''/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.read_dashboard_application\(uuid, uuid\)[\s\S]*?FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.read_dashboard_application\(uuid, uuid\)[\s\S]*?TO service_role/);
  assert.match(previousMigration, /CREATE OR REPLACE FUNCTION public\.read_dashboard_application/);
});

test("assignment identity projection is scoped and retains service-role-only access", () => {
  for (const field of ["previous_recruiter", "new_recruiter", "changed_by_profile", "full_name", "email"]) assert.match(assignmentIdentityMigration, new RegExp(`'${field}'`));
  assert.match(assignmentIdentityMigration, /LEFT JOIN public\.profiles AS previous_recruiter/);
  assert.match(assignmentIdentityMigration, /LEFT JOIN public\.profiles AS new_recruiter/);
  assert.match(assignmentIdentityMigration, /LEFT JOIN public\.profiles AS actor/);
  assert.match(assignmentIdentityMigration, /SECURITY DEFINER/);
  assert.match(assignmentIdentityMigration, /SET search_path = ''/);
  assert.match(assignmentIdentityMigration, /REVOKE ALL ON FUNCTION public\.read_dashboard_application\(uuid, uuid\)[\s\S]*?FROM PUBLIC, anon, authenticated, service_role/);
  assert.match(assignmentIdentityMigration, /GRANT EXECUTE ON FUNCTION public\.read_dashboard_application\(uuid, uuid\)[\s\S]*?TO service_role/);
  assert.doesNotMatch(assignmentIdentityMigration, /GRANT .* ON TABLE public\.profiles/);
});

test("assignment identity parser validates scoped identity objects and null identities", () => {
  assert.match(queries, /function parseProfileIdentity\(value: unknown\): ProfileIdentity \| null/);
  assert.match(queries, /if \(value == null\) return null/);
  assert.match(queries, /id: requiredUuid\(value\.id\)/);
  assert.match(queries, /full_name: requiredString\(value\.full_name\)/);
  assert.match(queries, /email: requiredString\(value\.email\)/);
  assert.match(queries, /previous_recruiter: parseProfileIdentity\(item\.previous_recruiter\)/);
  assert.match(queries, /new_recruiter: parseProfileIdentity\(item\.new_recruiter\)/);
  assert.match(queries, /changed_by_profile: parseProfileIdentity\(item\.changed_by_profile\)/);
});
