import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const script = await readFile(new URL("../docs/fix-create-job-draft-version-production.sql", import.meta.url), "utf8");
const migration = await readFile(new URL("../supabase/migrations/0019_job_draft_management.sql", import.meta.url), "utf8");

test("production replacement compares the exact ACL as an order-independent set", () => {
  assert.equal((script.match(/SELECT \* FROM actual EXCEPT SELECT \* FROM expected/g) ?? []).length, 2);
  assert.equal((script.match(/SELECT \* FROM expected EXCEPT SELECT \* FROM actual/g) ?? []).length, 2);
  assert.equal((script.match(/'postgres'::text, 'postgres'::text, 'EXECUTE'::text, false/g) ?? []).length, 2);
  assert.equal((script.match(/'service_role'::text, 'postgres'::text, 'EXECUTE'::text, false/g) ?? []).length, 2);
  assert.match(script, /acl\.grantee = 0\s+OR grantee\.rolname IN \('authenticated', 'anon'\)/);
  assert.equal((script.match(/has_function_privilege\('postgres', v_function_oid, 'EXECUTE'\)/g) ?? []).length, 2);
  assert.equal((script.match(/has_function_privilege\('service_role', v_function_oid, 'EXECUTE'\)/g) ?? []).length, 2);
  assert.equal((script.match(/has_function_privilege\('authenticated', v_function_oid, 'EXECUTE'\)/g) ?? []).length, 2);
  assert.equal((script.match(/has_function_privilege\('anon', v_function_oid, 'EXECUTE'\)/g) ?? []).length, 2);
});

test("production replacement does not add ACL changes or alter the corrected function body", () => {
  assert.doesNotMatch(script, /^\s*(GRANT|REVOKE)\b/gim);
  const functionPattern = /CREATE OR REPLACE FUNCTION public\.create_job_draft_version\([\s\S]*?\$function\$;/;
  assert.equal(script.match(functionPattern)?.[0], migration.match(functionPattern)?.[0]);
});

test("postflight lookup matches PostgreSQL input argument types rather than formatted identity text", () => {
  const postflight = script.slice(script.indexOf("DO $postflight$"));
  assert.match(postflight, /n\.nspname = 'public'[\s\S]*p\.proname = 'create_job_draft_version'[\s\S]*p\.proargtypes IS NOT DISTINCT FROM ARRAY\[/);
  assert.match(postflight, /'pg_catalog\.uuid'::regtype,[\s\S]*'pg_catalog\.uuid'::regtype[\s\S]*\]::oidvector/);
  assert.doesNotMatch(postflight, /pg_get_function_identity_arguments\(p\.oid\)\s*=\s*'uuid, uuid'/);
});
