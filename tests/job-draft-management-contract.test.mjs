import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const migration = await readFile(new URL("../supabase/migrations/0019_job_draft_management.sql", import.meta.url), "utf8");
const foundationJobMigration = await readFile(new URL("../supabase/migrations/0003_jobs_and_versions.sql", import.meta.url), "utf8");
const actions = await readFile(new URL("../src/server/jobs/actions.ts", import.meta.url), "utf8");
const createPage = await readFile(new URL("../src/app/dashboard/jobs/new/page.tsx", import.meta.url), "utf8");
const editPage = await readFile(new URL("../src/app/dashboard/jobs/[jobId]/edit/page.tsx", import.meta.url), "utf8");
const detailPage = await readFile(new URL("../src/app/dashboard/jobs/[jobId]/page.tsx", import.meta.url), "utf8");
const editor = await readFile(new URL("../src/components/jobs/job-editor-form.tsx", import.meta.url), "utf8");

test("job draft migration provides atomic create, clone, and draft update contracts", () => {
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.create_job_with_draft\(/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.create_job_draft_version\(/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.update_job_draft_version\(/);
  assert.match(migration, /PERFORM public\.require_active_job_admin\(p_actor_profile_id\)/g);
  assert.match(migration, /published_at IS NULL/);
  assert.match(foundationJobMigration, /Published job versions cannot be updated/);
  assert.match(migration, /SELECT COALESCE\(MAX\(version_rows\.version_number\), 0\) \+ 1/);
  assert.match(migration, /FOR UPDATE/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.create_job_with_draft/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.create_job_draft_version/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.update_job_draft_version/);
});

test("job actions require an active admin and never accept an actor from form data", () => {
  assert.match(actions, /requireAdmin\(\)/g);
  assert.match(actions, /p_actor_profile_id: profile\.id/g);
  assert.doesNotMatch(actions, /formData\.get\(["']actor/);
  assert.match(actions, /create_job_with_draft/);
  assert.match(actions, /create_job_draft_version/);
  assert.match(actions, /update_job_draft_version/);
});

test("job creation logs structured RPC diagnostics without returning raw errors", () => {
  assert.match(actions, /console\.error\("Job creation RPC failed", \{/);
  assert.match(actions, /operation: "create_job_with_draft"/);
  assert.match(actions, /message: error\.message/);
  assert.match(actions, /code: error\.code/);
  assert.match(actions, /details: error\.details/);
  assert.match(actions, /hint: error\.hint/);
  assert.match(actions, /return \{ ok: false, message: JOB_ERROR \};/);
  assert.doesNotMatch(actions, /message: error\.message[\s\S]{0,200}return \{ ok: false, message: error\.message/);
});

test("job creation validates canonical recruiter UUIDs and preserves null assignment", () => {
  assert.ok(actions.includes("const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;"));
  const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  assert.match("04b1c1c0-c149-43f2-9457-18ef3763b4ee", uuidPattern);
  assert.match("f617548c-98fc-4ce9-a3a0-b09d3bbeea92", uuidPattern);
  assert.doesNotMatch("04b1c1c0-c149-43f2-9457-18ef3763b4e", uuidPattern);
  assert.doesNotMatch("not-a-uuid", uuidPattern);
  assert.match(actions, /if \(recruiterId && !UUID_PATTERN\.test\(recruiterId\)\)/);
  assert.match(actions, /p_default_recruiter_id: recruiterId \|\| null/);
});

test("job editor snapshots scalar values and restores them after failed actions", () => {
  assert.match(editor, /submittedScalarValues = useRef<Record<string, string> \| null>\(null\)/);
  assert.match(editor, /new FormData\(form\)/);
  assert.match(editor, /if \(!state\.ok && state\.message && submittedScalarValues\.current\)/);
  assert.match(editor, /form\.elements\.namedItem\(name\)/);
  assert.match(editor, /criteria.*value=\{JSON\.stringify\(criteria\)\}/s);
  assert.match(editor, /questions.*value=\{JSON\.stringify\(questions\)\}/s);
});

test("job UI exposes admin-only creation, draft editing, and published-version cloning", () => {
  assert.match(createPage, /requireAdmin\(\)/);
  assert.match(createPage, /JobEditorForm/);
  assert.match(editPage, /requireAdmin\(\)/);
  assert.match(editPage, /published versions remain immutable|Published versions remain immutable/i);
  assert.match(detailPage, /CreateDraftVersionButton/);
  assert.match(detailPage, /JobDraftVersions jobId=\{job\.job_id\}/);
  assert.match(editor, /name="criteria"/);
  assert.match(editor, /name="questions"/);
  assert.match(editor, /Add criterion/);
  assert.match(editor, /Add question/);
});

test("job draft migration preserves the published job pointer while updating a draft", () => {
  const updateFunction = migration.slice(migration.indexOf("CREATE OR REPLACE FUNCTION public.update_job_draft_version"));
  assert.match(updateFunction, /IF v_current_version_id IS NULL THEN/);
  assert.match(updateFunction, /UPDATE public\.jobs/);
  assert.doesNotMatch(updateFunction, /current_job_version_id\s*=/);
  assert.match(updateFunction, /DELETE FROM public\.job_criteria WHERE job_version_id = p_job_version_id/);
  assert.match(updateFunction, /DELETE FROM public\.job_questions WHERE job_version_id = p_job_version_id/);
});

test("job draft updates reject closed and archived parent jobs", () => {
  const updateFunction = migration.slice(migration.indexOf("CREATE OR REPLACE FUNCTION public.update_job_draft_version"));
  assert.match(updateFunction, /IF v_job_status IN \('closed', 'archived'\) THEN/);
  assert.match(updateFunction, /Draft editing is not allowed for closed or archived jobs/);
  assert.match(updateFunction, /JOIN public\.job_versions AS source_version/);
  assert.match(updateFunction, /FOR UPDATE OF j/);
  const cloneFunction = migration.slice(migration.indexOf("CREATE OR REPLACE FUNCTION public.create_job_draft_version"), migration.indexOf("CREATE OR REPLACE FUNCTION public.update_job_draft_version"));
  assert.match(cloneFunction, /IF v_job\.status IN \('closed', 'archived'\) THEN/);
});

test("job draft update qualifies the version_number column reference", () => {
  const updateStart = migration.indexOf("CREATE OR REPLACE FUNCTION public.update_job_draft_version");
  const updateEnd = migration.indexOf("REVOKE ALL ON FUNCTION public.validate_job_draft_payload", updateStart);
  assert.ok(updateStart >= 0);
  assert.ok(updateEnd > updateStart);
  const updateFunction = migration.slice(updateStart, updateEnd);
  assert.match(updateFunction, /SELECT draft_version\.version_number\s+INTO v_version_number/);
  assert.match(updateFunction, /FROM public\.job_versions AS draft_version/);
  assert.match(updateFunction, /WHERE draft_version\.id = p_job_version_id/);
  assert.match(updateFunction, /AND draft_version\.job_id = v_job_id/);
  assert.match(updateFunction, /AND draft_version\.published_at IS NULL/);
  assert.doesNotMatch(updateFunction, /SELECT\s+version_number\s+INTO v_version_number/);
});

test("server validation does not coerce blank criterion or question numbers to zero", () => {
  assert.match(actions, /function requiredNonNegativeNumber/);
  assert.match(actions, /function requiredSortOrder/);
  assert.match(actions, /requiredNonNegativeNumber\(criterion\.weight/);
  assert.match(actions, /requiredSortOrder\(criterion\.sort_order/);
  assert.match(actions, /requiredSortOrder\(question\.sort_order/);
});

test("question options use the existing dropdown array contract", () => {
  assert.match(actions, /Array\.isArray\(options\)/);
  assert.match(actions, /questionType === "dropdown"/);
  assert.match(actions, /options\.some\(\(option\) => typeof option !== "string"/);
  assert.match(actions, /options are only valid for dropdown questions/);
  const validation = migration.slice(migration.indexOf("IF (v_item->>'question_type') = 'dropdown'"), migration.indexOf("END IF;\n    END LOOP;", migration.indexOf("IF (v_item->>'question_type') = 'dropdown'")));
  assert.match(validation, /IF NOT \(v_item \? 'options'\) THEN/);
  assert.match(validation, /IF pg_catalog\.jsonb_typeof\(v_item->'options'\) <> 'array' THEN/);
  assert.match(validation, /IF pg_catalog\.jsonb_array_length\(v_item->'options'\) = 0 THEN/);
  assert.ok(validation.indexOf("jsonb_typeof(v_item->'options')") < validation.indexOf("jsonb_array_length(v_item->'options')"));
  assert.match(migration, /jsonb_typeof\(option\.value\) <> 'string'/);
  assert.match(migration, /pg_catalog\.btrim\(option\.value #>> '\{\}'\) = ''/);
  assert.match(migration, /Options are only valid for dropdown questions/);
  assert.match(migration, /ELSIF v_item \? 'options'\s+AND pg_catalog\.jsonb_typeof\(v_item->'options'\) <> 'null'/);
});
