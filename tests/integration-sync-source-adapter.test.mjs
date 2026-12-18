import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

import { readAuthoritativeIntegrationSyncSource } from "../src/server/integration-sync/source-adapter.ts";

const destinationColumns = [
  "name", "years_of_experience", "software", "sector", "score", "strength", "gaps",
  "recommendation", "email", "date_added", "application_id",
];
const validHeaderMapping = Object.fromEntries(destinationColumns.map((key) => [key, key]));
const validColumnPositions = Object.fromEntries(destinationColumns.map((key, index) => [key, index + 1]));

test("calls the trusted source RPC with task and authenticated admin identity", async () => {
  const calls = [];
  const expected = {
    application: {
      id: "11111111-1111-4111-8111-111111111111",
      created_at: "2026-12-16T14:30:15.123456Z",
      candidate: { first_name: "Ada", last_name: "Lovelace", email: "ada@example.com" },
    },
    assessment: {
      id: "22222222-2222-4222-8222-222222222222",
      calculated_overall_score: "82.00",
      strengths: [],
      gaps: [],
      ai_recommendation: "maybe",
    },
    override: { id: "33333333-3333-4333-8333-333333333333", decision: "shortlist" },
    destination: {
      provider: "google_sheets", integration_key: "google_sheets",
      id: "44444444-4444-4444-8444-444444444444",
      agency_settings_id: "55555555-5555-4555-8555-555555555555",
      google_account_ref: "account-1", spreadsheet_id: "spreadsheet-1", sheet_gid: 123,
      sheet_title: "Talent Pool", destination_schema_version: "sheets-v1",
      header_mapping: validHeaderMapping, column_positions: validColumnPositions, write_range: "A:K", write_mode: "upsert_by_application_id",
    },
  };
  const client = {
    rpc(name, params) {
      calls.push({ name, params });
      return Promise.resolve({ data: expected, error: null });
    },
  };

  const result = await readAuthoritativeIntegrationSyncSource({
    client,
    taskId: "task-1",
    adminProfileId: "admin-1",
  });

  assert.deepEqual(result, expected);
  assert.deepEqual(calls, [{
    name: "read_integration_sync_approval_source",
    params: { p_task_id: "task-1", p_admin_profile_id: "admin-1" },
  }]);
});

test("rejects malformed source records and missing destination fields", async () => {
  const base = {
    application: {
      id: "11111111-1111-4111-8111-111111111111",
      created_at: "2026-12-16T14:30:15.123456Z",
      candidate: { first_name: "Ada", last_name: "Lovelace", email: "ada@example.com" },
    },
    assessment: { id: "22222222-2222-4222-8222-222222222222", calculated_overall_score: 82, strengths: [], gaps: [], ai_recommendation: "maybe" },
    override: null,
    destination: {
      provider: "google_sheets", integration_key: "google_sheets", id: "44444444-4444-4444-8444-444444444444",
      agency_settings_id: "55555555-5555-4555-8555-555555555555", google_account_ref: "account-1",
      spreadsheet_id: "spreadsheet-1", sheet_gid: 1, sheet_title: "Talent Pool", destination_schema_version: "sheets-v1",
      header_mapping: validHeaderMapping, column_positions: validColumnPositions, write_range: "A:K", write_mode: "upsert_by_application_id",
    },
  };

  for (const malformed of [
    { ...base, destination: { ...base.destination, spreadsheet_id: "" } },
    { ...base, destination: { ...base.destination, sheet_gid: -1 } },
    { ...base, destination: { ...base.destination, write_mode: "replace_all" } },
    { ...base, application: { ...base.application, candidate: { ...base.application.candidate, email: "not-an-email" } } },
    { ...base, assessment: { ...base.assessment, calculated_overall_score: NaN } },
    { ...base, assessment: { ...base.assessment, calculated_overall_score: Infinity } },
    { ...base, assessment: { ...base.assessment, calculated_overall_score: "" } },
    { ...base, assessment: { ...base.assessment, calculated_overall_score: "   " } },
    { ...base, destination: { ...base.destination, header_mapping: { ...base.destination.header_mapping, score: { label: "Score" } } } },
    { ...base, destination: { ...base.destination, column_positions: { ...base.destination.column_positions, score: "5" } } },
    { ...base, destination: { ...base.destination, header_mapping: { ...base.destination.header_mapping, score: "" } } },
    { ...base, application: { ...base.application, created_at: "2026-12-16" } },
    { ...base, application: { ...base.application, created_at: "12/16/2026" } },
    { ...base, application: { ...base.application, created_at: "2026-12-16T14:30:15" } },
  ]) {
    await assert.rejects(
      () => readAuthoritativeIntegrationSyncSource({
        client: { rpc: async () => ({ data: malformed, error: null }) },
        taskId: "task-1",
        adminProfileId: "admin-1",
      }),
      /required|invalid|email|ISO timestamp/,
    );
  }

  for (const score of ["82.00", 82]) {
    for (const created_at of ["2026-12-16T14:30:15Z", "2026-12-16T14:30:15.123456+01:00"]) {
      const result = await readAuthoritativeIntegrationSyncSource({
        client: { rpc: async () => ({ data: { ...base, assessment: { ...base.assessment, calculated_overall_score: score }, application: { ...base.application, created_at } }, error: null }) },
        taskId: "task-1",
        adminProfileId: "admin-1",
      });
      assert.equal(result.assessment.calculated_overall_score, score);
    }
  }
});

test("rejects RPC errors and incomplete source projections", async () => {
  await assert.rejects(
    () => readAuthoritativeIntegrationSyncSource({
      client: { rpc: async () => ({ data: null, error: new Error("not authorized") }) },
      taskId: "task-1",
      adminProfileId: "recruiter-1",
    }),
    /not authorized/,
  );

  await assert.rejects(
    () => readAuthoritativeIntegrationSyncSource({
      client: { rpc: async () => ({ data: { application: {} }, error: null }) },
      taskId: "task-1",
      adminProfileId: "admin-1",
    }),
    /invalid source shape/,
  );
});

test("keeps approved source selection ordering and agency boundary in SQL", async () => {
  const migration = await readFile("supabase/migrations/0009_integration_sync.sql", "utf8");

  assert.match(migration, /WHERE application_id = v_task\.application_id AND status = 'completed'[\s\S]*?ORDER BY assessment_number DESC, completed_at DESC, id DESC/);
  assert.match(migration, /WHERE assessment_id = v_assessment\.id AND application_id = v_task\.application_id[\s\S]*?ORDER BY created_at DESC, id DESC/);
  assert.match(migration, /agency_settings_id IN \(SELECT id FROM public\.agency_settings WHERE singleton_key = 'agency'\)/);
});

test("propagates the database rejection for a cross-agency destination", async () => {
  await assert.rejects(
    () => readAuthoritativeIntegrationSyncSource({
      client: { rpc: async () => ({ data: null, error: new Error("Active destination does not belong to this agency") }) },
      taskId: "task-1",
      adminProfileId: "admin-1",
    }),
    /does not belong to this agency/,
  );
});

