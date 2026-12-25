import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const migration = await readFile(new URL("../supabase/migrations/0019_job_draft_management.sql", import.meta.url), "utf8");
const start = migration.indexOf("CREATE OR REPLACE FUNCTION public.create_job_draft_version");
const end = migration.indexOf("CREATE OR REPLACE FUNCTION public.update_job_draft_version", start);
const createFunction = migration.slice(start, end);

test("create_job_draft_version qualifies job_versions columns that collide with RETURNS TABLE names", () => {
  assert.ok(start >= 0);
  assert.ok(end > start);
  assert.match(createFunction, /FROM public\.job_versions AS source_version/);
  assert.match(createFunction, /source_version\.id = v_job\.current_job_version_id/);
  assert.match(createFunction, /source_version\.job_id = p_job_id/);
  assert.match(createFunction, /source_version\.published_at IS NOT NULL/);
  assert.match(createFunction, /MAX\(version_rows\.version_number\)/);
  assert.match(createFunction, /FROM public\.job_versions AS version_rows/);
  assert.match(createFunction, /version_rows\.job_id = p_job_id/);
  assert.doesNotMatch(createFunction, /\bAND job_id\s*=/);
  assert.doesNotMatch(createFunction, /MAX\(\s*version_number\s*\)/);
  assert.doesNotMatch(createFunction, /\bWHERE job_id\s*=/);
});

test("create_job_draft_version preserves its return contract and security configuration", () => {
  assert.match(createFunction, /RETURNS TABLE \(job_id uuid, draft_version_id uuid, version_number integer\)/);
  assert.match(createFunction, /LANGUAGE plpgsql/);
  assert.match(createFunction, /SECURITY DEFINER/);
  assert.match(createFunction, /SET search_path = ''/);
  assert.match(createFunction, /RETURN QUERY SELECT p_job_id, v_version_id, v_next_version/);
});
