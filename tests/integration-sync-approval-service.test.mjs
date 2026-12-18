import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

import { createIntegrationSyncApprovalService } from "../src/server/integration-sync/approval-service.mjs";
import { canonicalizeAndHash } from "../src/server/integration-sync/canonicalization.mjs";

const source = {
  application: {
    id: "11111111-1111-4111-8111-111111111111",
    created_at: "2026-12-16T14:30:15.123456+00:00",
    candidate: { first_name: "Ada", last_name: "Lovelace", email: "ada@example.com" },
  },
  assessment: {
    id: "22222222-2222-4222-8222-222222222222",
    calculated_overall_score: "82.00",
    strengths: ["Evidence-backed"],
    gaps: ["Needs follow-up"],
    ai_recommendation: "maybe",
  },
  override: { id: "33333333-3333-4333-8333-333333333333", decision: "shortlist" },
  destination: {
    provider: "google_sheets",
    integration_key: "google_sheets",
    id: "44444444-4444-4444-8444-444444444444",
    agency_settings_id: "55555555-5555-4555-8555-555555555555",
    google_account_ref: "account-1",
    spreadsheet_id: "sheet-1",
    sheet_gid: 123,
    sheet_title: "Talent Pool",
    destination_schema_version: "sheets-v1",
    header_mapping: {},
    column_positions: {},
    write_range: "A:K",
    write_mode: "upsert_by_application_id",
  },
};

function makeService(overrides = {}) {
  const calls = [];
  const service = createIntegrationSyncApprovalService({
    getAuthenticatedActor: async () => ({ id: "admin-1" }),
    readAuthoritativeSource: async () => structuredClone(source),
    invokeRpc: async (name, params) => {
      calls.push({ name, params });
      return { id: "task-1", request_state: "approved" };
    },
    payloadVersion: "sheets-payload-v1",
    destinationSnapshotVersion: "sheets-destination-v1",
    ...overrides,
  });
  return { service, calls };
}

test("calls canonicalizeAndHash and passes exact JCS strings to the approval RPC", async () => {
  const canonicalizationCalls = [];
  const { service, calls } = makeService({
    canonicalizeAndHash(value) {
      const result = canonicalizeAndHash(value);
      canonicalizationCalls.push(result);
      return result;
    },
  });

  await service.approve({ taskId: "task-1" });
  const params = calls[0].params;

  assert.equal(calls[0].name, "approve_integration_sync");
  assert.equal(canonicalizationCalls.length, 2);
  assert.equal(typeof params.p_payload_jcs, "string");
  assert.equal(typeof params.p_destination_jcs, "string");
  assert.equal(params.p_admin_profile_id, "admin-1");
});

test("returns a minimal approval result without internal snapshots or hashes", async () => {
  const { service } = makeService({
    invokeRpc: async () => ({
      id: "task-1",
      request_state: "approved",
      operational_status: "queued",
      approved_payload: { email: "private@example.com" },
      approved_payload_jcs: '{"email":"private@example.com"}',
      approved_payload_hash: "secret-hash",
      approved_destination_snapshot: { spreadsheet_id: "secret-sheet" },
      approved_destination_snapshot_jcs: '{"spreadsheet_id":"secret-sheet"}',
      approved_destination_snapshot_hash: "secret-destination-hash",
    }),
  });

  const result = await service.approve({ taskId: "task-1" });
  assert.deepEqual(result.result, {
    id: "task-1",
    request_state: "approved",
    operational_status: "queued",
    approved_by: "admin-1",
    approved_at: null,
  });
  assert.equal("payload" in result, false);
  assert.equal("destination" in result, false);
  assert.equal(JSON.stringify(result).includes("secret-hash"), false);
  assert.equal(JSON.stringify(result).includes("secret-sheet"), false);
});

test("does not accept client payload data and uses authoritative source records", async () => {
  const { service, calls } = makeService();

  await service.approve({
    taskId: "task-1",
    approvedPayload: { name: "attacker", score: "0.00" },
    destinationSnapshot: { spreadsheet_id: "attacker-sheet" },
  });

  assert.equal(calls[0].params.p_approved_payload.name, "Ada Lovelace");
  assert.equal(calls[0].params.p_approved_payload.score, "82.00");
  assert.equal(calls[0].params.p_approved_payload.recommendation, "shortlist");
  assert.equal(calls[0].params.p_destination_jcs.includes("attacker-sheet"), false);
});

test("rejects unauthenticated approval before reading sources or invoking Supabase", async () => {
  let readCount = 0;
  let rpcCount = 0;
  const { service } = makeService({
    getAuthenticatedActor: async () => null,
    readAuthoritativeSource: async () => {
      readCount += 1;
      return source;
    },
    invokeRpc: async () => {
      rpcCount += 1;
    },
  });

  await assert.rejects(() => service.approve({ taskId: "task-1" }), /Authentication is required/);
  assert.equal(readCount, 0);
  assert.equal(rpcCount, 0);
});

test("keeps privileged credentials out of client-side code", async () => {
  const clientSource = await readFile("src/lib/supabase/client.ts", "utf8");
  const serverSource = await readFile("src/lib/supabase/privileged-server.ts", "utf8");

  assert.doesNotMatch(clientSource, /SUPABASE_SERVICE_ROLE_KEY/);
  assert.match(serverSource, /SUPABASE_SERVICE_ROLE_KEY/);
});

test("marks privileged integration modules as server-only", async () => {
  for (const file of [
    "src/lib/supabase/privileged-server.ts",
    "src/server/integration-sync/approval-server.ts",
    "src/server/integration-sync/source-adapter.ts",
  ]) {
    assert.match(await readFile(file, "utf8"), /import ["']server-only["'];/);
  }
});

