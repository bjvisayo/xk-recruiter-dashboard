import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const actions = await readFile(new URL("../src/server/jobs/actions.ts", import.meta.url), "utf8");
const updateAction = actions.slice(actions.indexOf("export async function updateJobDraftVersion"));

test("draft update RPC failures log structured diagnostics without exposing raw errors", () => {
  assert.match(updateAction, /console\.error\("Job draft update RPC failed", \{/);
  assert.match(updateAction, /operation: "update_job_draft_version"/);
  assert.match(updateAction, /message: error\.message/);
  assert.match(updateAction, /code: error\.code/);
  assert.match(updateAction, /details: error\.details/);
  assert.match(updateAction, /hint: error\.hint/);
  assert.match(updateAction, /return \{ ok: false, message: JOB_ERROR \};/);
  assert.doesNotMatch(updateAction, /return \{ ok: false, message: error\.message/);
});

test("unexpected draft update failures log only safe error metadata", () => {
  assert.match(updateAction, /console\.error\("Unexpected job draft update failure", \{/);
  assert.match(updateAction, /error instanceof Error \? \{ name: error\.name, message: error\.message \} : \{ name: "UnknownError", message: "Non-Error exception" \}/);
});

test("draft update behavior and RPC arguments remain intact", () => {
  assert.match(updateAction, /const \{ profile \} = await requireAdmin\(\)/);
  assert.match(updateAction, /const versionId = textField\(formData, "versionId", 100\)/);
  assert.match(updateAction, /rpc\("update_job_draft_version", \{/);
  assert.match(updateAction, /p_actor_profile_id: profile\.id/);
  assert.match(updateAction, /p_job_version_id: versionId/);
  assert.match(updateAction, /p_criteria: payload\.criteria/);
  assert.match(updateAction, /p_questions: payload\.questions/);
  assert.ok(updateAction.includes("revalidatePath(`/dashboard/jobs/${result.jobId}`)"));
  assert.match(updateAction, /return \{ ok: true, message: "Job draft saved\."/);
});
