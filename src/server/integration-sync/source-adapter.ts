import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";

export type IntegrationSyncApprovalSource = {
  application: {
    id: string;
    created_at: string;
    candidate: {
      first_name: string;
      last_name: string;
      email: string;
    };
  };
  assessment: {
    id: string;
    calculated_overall_score: number | string;
    strengths: string[];
    gaps: string[];
    ai_recommendation: string | null;
  };
  override: { id: string; decision: string } | null;
  destination: {
    provider: string;
    integration_key: string;
    id: string;
    agency_settings_id: string;
    google_account_ref: string;
    spreadsheet_id: string;
    sheet_gid: number;
    sheet_title: string;
    destination_schema_version: string;
    header_mapping: Record<string, unknown>;
    column_positions: Record<string, unknown>;
    write_range: string;
    write_mode: string;
  };
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const ISO_TIMESTAMP_PATTERN = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:\d{2})$/;
const RECOMMENDATIONS = new Set(["shortlist", "maybe", "review_for_rejection"]);
const DESTINATION_COLUMNS = [
  "name", "years_of_experience", "software", "sector", "score", "strength", "gaps",
  "recommendation", "email", "date_added", "application_id",
];

function requireNonEmptyString(value: unknown, label: string): asserts value is string {
  if (typeof value !== "string" || value.trim() === "") {
    throw new Error(`${label} is required`);
  }
}

function requireUuid(value: unknown, label: string): asserts value is string {
  requireNonEmptyString(value, label);
  if (!UUID_PATTERN.test(value)) throw new Error(`${label} must be a UUID`);
}

function requireStringArray(value: unknown, label: string): asserts value is string[] {
  if (!Array.isArray(value) || value.some((item) => typeof item !== "string" || item.trim() === "")) {
    throw new Error(`${label} must be an array of non-empty strings`);
  }
}

function requireScore(value: unknown, label: string): asserts value is number | string {
  if (typeof value === "string" && value.trim() === "") {
    throw new Error(`${label} is invalid`);
  }
  if (typeof value !== "number" && typeof value !== "string") {
    throw new Error(`${label} is invalid`);
  }
  const score = Number(value);
  if (!Number.isFinite(score) || score < 0 || score > 100) {
    throw new Error(`${label} is invalid`);
  }
}

function requireJsonObject(value: unknown, label: string): asserts value is Record<string, unknown> {
  if (!isRecord(value) || Object.getPrototypeOf(value) !== Object.prototype) {
    throw new Error(`${label} must be an object`);
  }
}

function requireDestinationMappings(headerMapping: unknown, columnPositions: unknown): void {
  requireJsonObject(headerMapping, "destination.header_mapping");
  requireJsonObject(columnPositions, "destination.column_positions");

  for (const column of DESTINATION_COLUMNS) {
    const header = headerMapping[column];
    if (typeof header !== "string" || header.trim() === "") {
      throw new Error(`destination.header_mapping is invalid for ${column}`);
    }

    const position = columnPositions[column];
    if (typeof position !== "number" || !Number.isInteger(position) || position < 1 || position > 1000) {
      throw new Error(`destination.column_positions is invalid for ${column}`);
    }
  }
}

function requireDate(value: unknown, label: string): asserts value is string {
  requireNonEmptyString(value, label);
  if (!ISO_TIMESTAMP_PATTERN.test(value) || Number.isNaN(Date.parse(value))) {
    throw new Error(`${label} must be an ISO timestamp`);
  }
}

function requireSource(value: unknown): IntegrationSyncApprovalSource {
  if (!isRecord(value) || !isRecord(value.application) || !isRecord(value.application.candidate) || !isRecord(value.assessment) || !isRecord(value.destination)) {
    throw new Error("Approval source RPC returned an invalid source shape");
  }

  const source = value as unknown as IntegrationSyncApprovalSource;
  requireUuid(source.application.id, "application.id");
  requireDate(source.application.created_at, "application.created_at");
  requireNonEmptyString(source.application.candidate.first_name, "candidate.first_name");
  requireNonEmptyString(source.application.candidate.last_name, "candidate.last_name");
  requireNonEmptyString(source.application.candidate.email, "candidate.email");
  if (!EMAIL_PATTERN.test(source.application.candidate.email)) throw new Error("candidate.email must be an email");

  requireUuid(source.assessment.id, "assessment.id");
  requireScore(source.assessment.calculated_overall_score, "assessment.calculated_overall_score");
  requireStringArray(source.assessment.strengths, "assessment.strengths");
  requireStringArray(source.assessment.gaps, "assessment.gaps");
  if (source.assessment.ai_recommendation !== null) {
    requireNonEmptyString(source.assessment.ai_recommendation, "assessment.ai_recommendation");
    if (!RECOMMENDATIONS.has(source.assessment.ai_recommendation)) throw new Error("assessment.ai_recommendation is invalid");
  }

  if (source.override !== null) {
    if (!isRecord(source.override)) throw new Error("override must be null or an object");
    requireUuid(source.override.id, "override.id");
    requireNonEmptyString(source.override.decision, "override.decision");
    if (!RECOMMENDATIONS.has(source.override.decision)) throw new Error("override.decision is invalid");
  }

  requireNonEmptyString(source.destination.provider, "destination.provider");
  if (source.destination.provider !== "google_sheets") throw new Error("destination.provider must be google_sheets");
  requireNonEmptyString(source.destination.integration_key, "destination.integration_key");
  requireUuid(source.destination.id, "destination.id");
  requireUuid(source.destination.agency_settings_id, "destination.agency_settings_id");
  requireNonEmptyString(source.destination.google_account_ref, "destination.google_account_ref");
  requireNonEmptyString(source.destination.spreadsheet_id, "destination.spreadsheet_id");
  if (!Number.isSafeInteger(source.destination.sheet_gid) || source.destination.sheet_gid < 0) throw new Error("destination.sheet_gid is invalid");
  requireNonEmptyString(source.destination.sheet_title, "destination.sheet_title");
  requireNonEmptyString(source.destination.destination_schema_version, "destination.destination_schema_version");
  requireDestinationMappings(source.destination.header_mapping, source.destination.column_positions);
  requireNonEmptyString(source.destination.write_range, "destination.write_range");
  if (!["upsert_by_application_id", "append_deduplicated"].includes(source.destination.write_mode)) {
    throw new Error("destination.write_mode is invalid");
  }

  return source;
}

/** Reads the narrowly scoped authoritative source projection from Supabase. */
export async function readAuthoritativeIntegrationSyncSource({
  client,
  taskId,
  adminProfileId,
}: {
  client: SupabaseClient;
  taskId: string;
  adminProfileId: string;
}): Promise<IntegrationSyncApprovalSource> {
  const { data, error } = await client.rpc("read_integration_sync_approval_source", {
    p_task_id: taskId,
    p_admin_profile_id: adminProfileId,
  });

  if (error) {
    throw error;
  }

  return requireSource(data);
}

