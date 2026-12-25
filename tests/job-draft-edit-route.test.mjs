import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const editPage = await readFile("src/app/dashboard/jobs/[jobId]/edit/page.tsx", "utf8");
const draftVersions = await readFile("src/components/jobs/job-draft-versions.tsx", "utf8");
const editor = await readFile("src/components/jobs/job-editor-form.tsx", "utf8");

const uuidPatternSource = editPage.match(/const UUID_PATTERN = (\/.*\/i);/)?.[1];
assert.ok(uuidPatternSource, "edit page must declare UUID_PATTERN");
const uuidPattern = Function(`return ${uuidPatternSource}`)();

test("edit page accepts valid job UUIDs and rejects invalid UUIDs", () => {
  assert.equal(uuidPattern.test("123e4567-e89b-12d3-a456-426614174000"), true);
  assert.equal(uuidPattern.test("123e4567-e89b-12d3-a456-42661417400"), false);
  assert.equal(uuidPattern.test("not-a-uuid"), false);
});

test("draft edit navigation keeps the job ID in the path and version ID in the query", () => {
  assert.match(editPage, /type Props = \{ params: Promise<\{ jobId: string \}>; searchParams: Promise<\{ versionId\?: string \}> \}/);
  assert.match(editPage, /const \{ jobId \} = await params/);
  assert.match(editPage, /query\.versionId/);
  assert.match(draftVersions, /href=\{`\/dashboard\/jobs\/\$\{jobId\}\/edit\?versionId=\$\{version\.id\}`\}/);
});

test("saved draft editor does not redirect again when reopened from job details", () => {
  assert.match(editor, /const handledSuccess = useRef\(false\)/);
  assert.match(editor, /if \(state\.ok && state\.jobId && !handledSuccess\.current\)/);
  assert.match(editor, /handledSuccess\.current = true/);
  assert.match(editor, /router\.replace\(`\/dashboard\/jobs\/\$\{state\.jobId\}`\)/);
  assert.doesNotMatch(editor, /router\.push\(`\/dashboard\/jobs\/\$\{state\.jobId\}`\)/);
});
