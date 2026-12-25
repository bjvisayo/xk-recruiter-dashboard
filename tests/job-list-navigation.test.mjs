import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const list = await readFile(new URL("../src/components/jobs/job-list.tsx", import.meta.url), "utf8");
const page = await readFile(new URL("../src/app/dashboard/jobs/page.tsx", import.meta.url), "utf8");
const detail = await readFile(new URL("../src/app/dashboard/jobs/[jobId]/page.tsx", import.meta.url), "utf8");

test("job rows support mouse and keyboard navigation without a nested View link", () => {
  assert.match(list, /useRouter/);
  assert.match(list, /role="link"/);
  assert.match(list, /tabIndex=\{0\}/);
  assert.match(list, /onClick=\{\(event\) =>/);
  assert.match(list, /onKeyDown=\{\(event\) =>/);
  assert.match(list, /event\.key === "Enter"/);
  assert.match(list, /router\.push\(href\)/);
  assert.match(list, /focus-visible:outline-2/);
  assert.doesNotMatch(list, /\bView\b/);
  assert.doesNotMatch(list, /<Link\b/);
});

test("job row navigation preserves supported list filters and pagination", () => {
  assert.match(page, /returnParams\.set\("search", search\)/);
  assert.match(page, /returnParams\.set\("status", status\)/);
  assert.match(page, /returnParams\.set\("page", String\(page\)\)/);
  assert.match(page, /returnQuery=\{returnParams\.toString\(\)\}/);
  assert.match(list, /`\/dashboard\/jobs\/\$\{jobId\}\$\{returnQuery \? `\?\$\{returnQuery\}` : ""\}`/);
});

test("job detail provides a safe filtered back link", () => {
  assert.match(detail, /searchParams: Promise<JobListSearchParams>/);
  assert.match(detail, /function jobListHref/);
  assert.match(detail, /<Link href=\{jobListHref\(listSearchParams\)\}/);
  assert.match(detail, /← Back to Jobs/);
  assert.match(detail, /for \(const key of \["search", "status", "page"\]/);
});

test("published detail selection remains separate from draft versions", () => {
  assert.match(detail, /job\.current_job_version \?/);
  assert.match(detail, /JobVersionDetails version=\{job\.current_job_version\}/);
  assert.match(detail, /JobDraftVersions jobId=\{job\.job_id\}/);
  assert.doesNotMatch(detail, /version_number.*sort|sort.*version_number/);
});

test("job row clicks do not consume future interactive descendants", () => {
  assert.match(list, /isInteractiveTarget/);
  assert.match(list, /interactiveTarget !== null && interactiveTarget !== currentTarget/);
});
