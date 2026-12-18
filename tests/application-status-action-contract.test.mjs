import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const action = await readFile(new URL("../src/server/applications/actions.ts", import.meta.url), "utf8");
const types = await readFile(new URL("../src/lib/applications/types.ts", import.meta.url), "utf8");

test("status action contains all database-supported statuses", () => {
  for (const status of ["new", "screening", "shortlisted", "interview_scheduled", "interviewed", "hired", "rejected", "on_hold", "withdrawn"]) {
    assert.match(types, new RegExp(`\\"${status}\\"`));
  }
});

test("status action enforces reason and withdrawal requirements", () => {
  assert.match(action, /requiredReasonStatuses/);
  assert.match(action, /A change reason is required/);
  assert.match(action, /A withdrawal reason is required/);
  assert.match(action, /Withdrawal reason is only valid for withdrawn applications/);
});

test("status action derives actor from the verified profile and calls the approved RPC", () => {
  assert.match(action, /requireActiveProfile\(\)/);
  assert.match(action, /p_changed_by: profile\.id/);
  assert.doesNotMatch(action, /formData\.get\(["'](?:actor|actorId|changedBy|changed_by)["']/i);
  assert.match(action, /rpc\(["']change_application_status["']/);
  assert.match(action, /revalidatePath\("\/dashboard\/applications"\)/);
});

test("status action validates the RPC response and hides database errors", () => {
  assert.match(action, /validateRpcResult/);
  assert.match(action, /We could not update the application status/);
  assert.match(action, /catch \{/);
  assert.match(action, /typeof result\.changed !== "boolean"/);
});
