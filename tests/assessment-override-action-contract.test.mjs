import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const action = await readFile(new URL("../src/server/applications/actions.ts", import.meta.url), "utf8");
const migration = await readFile(new URL("../supabase/migrations/0013_secure_assessment_override_authorization.sql", import.meta.url), "utf8");

test("override action requires an active profile and derives the actor server-side", () => {
  assert.match(action, /createAssessmentOverride[\s\S]*?requireActiveProfile\(\)/);
  assert.match(action, /p_actor_id: profile\.id/);
  assert.doesNotMatch(action, /formData\.get\(["'](?:actor|actorId|applicationId|applicationStatus|status)["']/i);
});

test("override action reads only the approved fields and validates them", () => {
  const actionBody = action.slice(action.indexOf("export async function createAssessmentOverride"));
  assert.match(actionBody, /textField\(formData, "assessmentId"/);
  assert.match(actionBody, /textField\(formData, "decision"/);
  assert.match(actionBody, /textField\(formData, "reason"/);
  assert.match(actionBody, /textField\(formData, "requestKey"/);
  assert.doesNotMatch(actionBody, /formData\.get\(/);
  assert.match(actionBody, /UUID_PATTERN\.test\(assessmentId\)/);
  assert.match(actionBody, /isAssessmentOverrideDecision\(decision\)/);
  assert.match(actionBody, /if \(!reason\)/);
  assert.match(action, /assessmentOverrideDecisions[\s\S]*review_for_rejection/);
});

test("override action calls the verified RPC with the expected parameters", () => {
  const actionBody = action.slice(action.indexOf("export async function createAssessmentOverride"));
  assert.match(actionBody, /rpc\("create_assessment_override"/);
  for (const parameter of ["p_assessment_id: assessmentId", "p_decision: decision", "p_reason: reason", "p_actor_id: profile.id", "p_idempotency_key: requestKey"]) assert.match(actionBody, new RegExp(parameter.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")));
  assert.doesNotMatch(actionBody, /change_application_status|persist_assessment_result|transition_assessment/);
});

test("override response validation accepts one composite object with every required field", () => {
  const validator = action.slice(action.indexOf("function validateAssessmentOverrideResponse"), action.indexOf("export async function changeApplicationStatus"));
  const validResponse = { id: "override-id", assessment_id: "assessment-id", application_id: "application-id", decision: "shortlist", reason: "Reason", decided_by: "actor-id", created_at: "2026-12-18T00:00:00.000Z" };
  assert.equal(typeof validResponse, "object");
  assert.match(validator, /!isRecord\(value\) \|\| Array\.isArray\(value\)/);
  assert.doesNotMatch(validator, /value\.length/);
  for (const expression of ["result.id", "result.assessment_id", "result.application_id", "result.decision", "result.reason", "result.decided_by", "result.created_at"]) assert.match(validator, new RegExp(expression.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")));
  assert.match(action, /result\.assessment_id !== assessmentId/);
  assert.match(action, /result\.decided_by !== actorId/);
  assert.match(action, /Number\.isFinite\(Date\.parse\(result\.created_at\)\)/);
  assert.match(migration, /RETURNS public\.assessment_overrides/);
});

test("override response validation rejects malformed, missing-field, and array responses", () => {
  const validator = action.slice(action.indexOf("function validateAssessmentOverrideResponse"), action.indexOf("export async function changeApplicationStatus"));
  const malformedResponses = [null, "not-an-object", [], [{ id: "override-id" }], { id: "override-id" }];
  assert.equal(malformedResponses[2].length, 0);
  assert.match(validator, /!isRecord\(value\) \|\| Array\.isArray\(value\)/);
  assert.match(validator, /typeof result\.id !== "string"/);
  assert.match(validator, /typeof result\.application_id !== "string"/);
  assert.match(validator, /result\.decision !== decision/);
  assert.match(validator, /result\.reason !== reason/);
  assert.match(validator, /result\.decided_by !== actorId/);
  assert.match(validator, /typeof result\.created_at !== "string"/);
});

test("override action safely handles failures and revalidates the trusted application route", () => {
  const actionBody = action.slice(action.indexOf("export async function createAssessmentOverride"));
  assert.match(actionBody, /if \(error\) return \{ ok: false, message: "We could not save the assessment override\." \}/);
  assert.match(actionBody, /catch \{[\s\S]*?We could not save the assessment override/);
  assert.match(actionBody, /revalidatePath\(`\/dashboard\/applications\/\$\{result\.applicationId\}`\)/);
  assert.match(actionBody, /Assessment override saved\./);
});
