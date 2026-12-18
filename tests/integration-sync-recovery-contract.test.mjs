import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const migration = await readFile("supabase/migrations/0009_integration_sync.sql", "utf8");

test("recovery requires a currently expired database-clock lease", () => {
  assert.match(migration, /v_task\.lease_expires_at>=v_now/);
  assert.match(migration, /lease_expires_at < pg_catalog\.clock_timestamp\(\)/);
  assert.match(migration, /operational_status = 'processing'/);
});

test("recovery preserves claim and attempt projection fencing", () => {
  assert.match(migration, /v_worker_id := v_task\.locked_by/);
  assert.match(migration, /locked_by<>p_worker_id OR v_task\.claim_token<>p_claim_token/);
  assert.match(migration, /current_attempt_number IS NULL OR v_task\.current_provider_attempt_phase NOT IN \('prepared','started'\)/);
  assert.match(migration, /INSERT INTO public\.integration_sync_attempts\(id,integration_sync_task_id,attempt_number/);
  assert.match(migration, /VALUES\(v_task\.current_attempt_id,v_task\.id,v_task\.current_attempt_number/);
});

test("started recovery is uncertain and is never blindly requeued", () => {
  assert.match(migration, /v_outcome := 'uncertain'/);
  assert.match(migration, /operational_status='failed',active_sync=true,reconciliation_required=true/);
  assert.match(migration, /current_attempt_outcome=v_outcome/);
});

test("scheduler is idempotent and isolates per-task failures", () => {
  assert.match(migration, /FOR UPDATE SKIP LOCKED/);
  assert.match(migration, /EXCEPTION WHEN OTHERS THEN\s+RAISE LOG 'Integration sync recovery failed/);
  assert.match(migration, /jobname = 'xk-integration-sync-recovery'/);
  assert.match(migration, /cron\.schedule\(/);
});

test("recovery has no API-role or service-role execution grant", () => {
  assert.match(
    migration,
    /REVOKE ALL ON FUNCTION public\.recover_expired_integration_sync_task\(uuid\) FROM PUBLIC, anon, authenticated, service_role;/,
  );
  assert.match(
    migration,
    /REVOKE ALL ON FUNCTION public\.run_expired_integration_sync_recovery\(integer\) FROM PUBLIC, anon, authenticated, service_role;/,
  );
  assert.doesNotMatch(
    migration,
    /GRANT EXECUTE ON FUNCTION public\.recover_expired_integration_sync_task\(uuid\) TO service_role/,
  );
});

