import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const actions = await readFile("src/server/jobs/actions.ts", "utf8");
const detailPage = await readFile("src/app/dashboard/jobs/[jobId]/page.tsx", "utf8");
const drafts = await readFile("src/components/jobs/job-draft-versions.tsx", "utf8");
const publishButton = await readFile("src/components/jobs/publish-job-version-button.tsx", "utf8");
const versionDetails = await readFile("src/components/jobs/job-version-details.tsx", "utf8");

test("publishing action is admin-only, derives actor identity, and uses the privileged RPC", () => {
  assert.match(actions, /export async function publishJobVersion/);
  assert.match(actions, /const \{ profile \} = await requireAdmin\(\)/);
  assert.match(actions, /rpc\("publish_job_version"/);
  assert.match(actions, /p_job_version_id: versionId/);
  assert.match(actions, /p_actor_profile_id: profile\.id/);
  assert.match(actions, /revalidatePath\("\/dashboard\/jobs"\)/);
  assert.match(actions, /revalidatePath\(`\/dashboard\/jobs\/\$\{jobId\}`\)/);
  assert.match(actions, /Job version publication RPC failed/);
  assert.match(actions, /return \{ ok: false, message: PUBLISH_ERROR \}/);
  assert.doesNotMatch(actions, /formData\.get\(["']actor/);
});

test("publishing UI is admin-only and only offers eligible unpublished drafts", () => {
  assert.match(detailPage, /profile\.role === "admin"/);
  assert.match(detailPage, /jobTitle=\{job\.title\}/);
  assert.match(detailPage, /jobStatus=\{job\.status\}/);
  assert.match(drafts, /publishableStatuses/);
  assert.match(drafts, /!version\.published_at/);
  assert.match(drafts, /PublishJobVersionButton/);
  assert.match(publishButton, /DialogTitle>Publish this job version\?/);
  assert.match(publishButton, /draft version \{versionNumber\}/);
  assert.match(publishButton, /name="versionId"/);
  assert.match(publishButton, /Confirm publish/);
  assert.match(publishButton, /role=\{state\.ok \? "status" : "alert"\}/);
});

test("publishing preserves immutable-version messaging and successful current-version refresh", () => {
  assert.match(publishButton, /Published versions are immutable/);
  assert.match(actions, /Job draft published\./);
  assert.match(detailPage, /JobVersionDetails version=\{job\.current_job_version\}/);
});

test("published and draft version cards render their own titles and remain separate", () => {
  assert.match(versionDetails, /\{version\.title\}/);
  assert.match(detailPage, /JobVersionDetails version=\{job\.current_job_version\}/);
  assert.match(drafts, /heading=\{`Draft version \$\{version\.version_number\}`\}/);
  assert.match(detailPage, /job\.draft_versions/);
});
