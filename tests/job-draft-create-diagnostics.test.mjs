import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const actions = await readFile(new URL("../src/server/jobs/actions.ts", import.meta.url), "utf8");
const createAction = actions.slice(actions.indexOf("export async function createJobDraftVersion"), actions.indexOf("export async function updateJobDraftVersion"));

test("draft version creation RPC failures log structured diagnostics without exposing raw errors", () => {
  assert.match(createAction, /console\.error\("Job draft version creation RPC failed", \{/);
  assert.match(createAction, /operation: "create_job_draft_version"/);
  assert.match(createAction, /message: error\.message/);
  assert.match(createAction, /code: error\.code/);
  assert.match(createAction, /details: error\.details/);
  assert.match(createAction, /hint: error\.hint/);
  assert.match(createAction, /return \{ ok: false, message: "We could not create a new job draft version\." \};/);
  assert.doesNotMatch(createAction, /return \{ ok: false, message: error\.message/);
});

test("unexpected draft version creation failures log only safe error metadata", () => {
  assert.match(createAction, /console\.error\("Unexpected job draft version creation failure", \{/);
  assert.match(createAction, /error instanceof Error \? \{ name: error\.name, message: error\.message \} : \{ name: "UnknownError", message: "Non-Error exception" \}/);
});

test("draft version creation authorization, RPC arguments, and success behavior remain intact", () => {
  assert.match(createAction, /const \{ profile \} = await requireAdmin\(\)/);
  assert.match(createAction, /const jobId = textField\(formData, "jobId", 100\)/);
  assert.match(createAction, /rpc\("create_job_draft_version", \{/);
  assert.match(createAction, /p_actor_profile_id: profile\.id/);
  assert.match(createAction, /p_job_id: jobId/);
  assert.ok(createAction.includes('revalidatePath("/dashboard/jobs")'));
  assert.ok(createAction.includes("revalidatePath(`/dashboard/jobs/${jobId}`)"));
  assert.match(createAction, /return \{ ok: true, message: "Draft version created\."/);
});
