import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const action = await readFile("src/server/applications/assignment.ts", "utf8");
const query = await readFile("src/server/applications/recruiter-queries.ts", "utf8");
const control = await readFile("src/components/applications/application-assignment-action.tsx", "utf8");
const page = await readFile("src/app/dashboard/applications/[applicationId]/page.tsx", "utf8");
const history = await readFile("src/components/applications/application-history.tsx", "utf8");

test("administrator assignment action uses server-derived actor and existing assignment RPC", () => {
  assert.match(action, /const \{ profile \} = await requireAdmin\(\)/);
  assert.match(action, /p_changed_by: profile\.id/);
  assert.match(action, /rpc\("assign_application"/);
  assert.doesNotMatch(action, /system_assign_application/);
  assert.match(action, /p_new_recruiter_id: recruiterId/);
  assert.match(action, /p_reason: reason \|\| null/);
});

test("assignment action validates application and recruiter UUIDs, reason, and safe RPC shape", () => {
  assert.match(action, /UUID_PATTERN\.test\(applicationId\)/);
  assert.match(action, /UUID_PATTERN\.test\(recruiterId\)/);
  assert.match(action, /normalizedReason/);
  assert.match(action, /result\.application_id !== applicationId/);
  assert.match(action, /result\.new_recruiter_id !== recruiterId/);
  assert.match(action, /We could not update the application assignment/);
});

test("active recruiter selector uses the admin-only recruiter RPC and validated fields", () => {
  assert.match(query, /requireAdmin\(\)/);
  assert.match(query, /rpc\("list_active_recruiters"/);
  assert.match(query, /recruiter_id/);
  assert.match(query, /full_name/);
  assert.match(query, /email/);
  assert.match(query, /Array\.isArray\(value\)/);
  assert.doesNotMatch(query, /from\("profiles"\)/);
});

test("detail UI limits controls to administrators and supports assignment states", () => {
  assert.match(page, /profile\.role === "admin" \? await listActiveRecruiters\(\) : null/);
  assert.match(page, /recruiters && <ApplicationAssignmentAction/);
  assert.match(control, /const submitAssignment = async/);
  assert.match(control, /await assignApplication\(previousState, formData\)/);
  assert.match(control, /useActionState\(submitAssignment, initialState\)/);
  assert.match(control, /disabled=\{pending\}/);
  assert.match(control, /Unassigned/);
  assert.match(control, /useState\(assignedRecruiterId \?\? ""\)/);
  assert.match(control, /value=\{selectedRecruiterId\}/);
  assert.match(control, /onChange=\{\(event\) => setSelectedRecruiterId\(event\.target\.value\)\}/);
  assert.match(control, /setSelectedRecruiterId\(assignedRecruiterId \?\? ""\)/);
  assert.match(control, /router\.refresh\(\)/);
});

test("assignment history uses the existing detail response", () => {
  assert.match(page, /assignments=\{application\.assignment_history\}/);
  assert.match(history, /item\.previous_recruiter/);
  assert.match(history, /item\.new_recruiter/);
  assert.match(history, /item\.changed_by_profile/);
  assert.match(history, /item\.reason/);
  assert.match(history, /item\.created_at/);
  assert.match(history, /value\.full_name/);
  assert.match(history, /value\.email/);
  assert.match(history, /Unassigned/);
  assert.doesNotMatch(history, /identity\(item\.previous_recruiter_id\)/);
});
