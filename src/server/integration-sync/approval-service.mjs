import "server-only";

import { canonicalizeAndHash as defaultCanonicalizeAndHash } from "./canonicalization.mjs";

const APPROVAL_RPC = "approve_integration_sync";

function requireNonEmpty(value, label) {
  if (typeof value !== "string" || value.trim() === "") {
    throw new TypeError(`${label} is required`);
  }
  return value;
}

function formatUtcRfc3339Microseconds(value) {
  const input = requireNonEmpty(value, "application.created_at");
  const match = input.match(
    /^(?<date>\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(?<fraction>\d{1,9}))?(?<zone>Z|[+-]\d{2}:\d{2})$/,
  );
  const instant = new Date(input);

  if (!match || Number.isNaN(instant.getTime())) {
    throw new TypeError("application.created_at must be an ISO-8601 timestamp");
  }

  const fraction = (match.groups.fraction ?? "").padEnd(6, "0").slice(0, 6);
  return `${instant.toISOString().slice(0, 19)}.${fraction}Z`;
}

function formatScore(value) {
  const score = Number(value);
  if (!Number.isFinite(score) || score < 0 || score > 100) {
    throw new TypeError("assessment.calculated_overall_score is invalid");
  }
  return score.toFixed(2);
}

function requireStringArray(value, label) {
  if (!Array.isArray(value) || value.some((item) => typeof item !== "string")) {
    throw new TypeError(`${label} must be an array of strings`);
  }
  return value;
}

function buildApprovedPayload(source) {
  const { application, assessment, override } = source;
  const candidate = application.candidate;

  return {
    name: `${requireNonEmpty(candidate.first_name, "candidate.first_name")} ${requireNonEmpty(candidate.last_name, "candidate.last_name")}`,
    years_of_experience: null,
    software: null,
    sector: null,
    score: formatScore(assessment.calculated_overall_score),
    strength: requireStringArray(assessment.strengths, "assessment.strengths"),
    gaps: requireStringArray(assessment.gaps, "assessment.gaps"),
    recommendation: requireNonEmpty(
      override?.decision ?? assessment.ai_recommendation,
      "assessment recommendation",
    ),
    email: requireNonEmpty(candidate.email, "candidate.email"),
    date_added: formatUtcRfc3339Microseconds(application.created_at),
    application_id: requireNonEmpty(application.id, "application.id"),
  };
}

function buildDestinationSnapshot(destination) {
  return {
    provider: destination.provider,
    integration_key: destination.integration_key,
    destination_id: destination.id,
    agency_settings_id: destination.agency_settings_id,
    google_account_ref: destination.google_account_ref,
    spreadsheet_id: destination.spreadsheet_id,
    sheet_gid: destination.sheet_gid,
    sheet_title: destination.sheet_title,
    destination_schema_version: destination.destination_schema_version,
    header_mapping: destination.header_mapping,
    column_positions: destination.column_positions,
    write_range: destination.write_range,
    write_mode: destination.write_mode,
  };
}

/**
 * Creates the application-server approval boundary. The source reader is a
 * trusted server-side adapter; the public caller supplies only taskId.
 */
export function createIntegrationSyncApprovalService({
  getAuthenticatedActor,
  readAuthoritativeSource,
  invokeRpc,
  payloadVersion,
  destinationSnapshotVersion,
  canonicalizeAndHash = defaultCanonicalizeAndHash,
}) {
  if (typeof readAuthoritativeSource !== "function" || typeof invokeRpc !== "function") {
    throw new TypeError("Trusted source reader and RPC invoker are required");
  }

  return Object.freeze({
    async approve({ taskId }) {
      requireNonEmpty(taskId, "taskId");
      const actor = await getAuthenticatedActor();

      if (!actor?.id) {
        throw new Error("Authentication is required to approve integration sync");
      }

      // The database RPC remains authoritative for active-admin role checks.
      const source = await readAuthoritativeSource({ taskId, actorId: actor.id });
      const approvedPayload = buildApprovedPayload(source);
      const destinationSnapshot = buildDestinationSnapshot(source.destination);
      const payload = canonicalizeAndHash(approvedPayload);
      const destination = canonicalizeAndHash(destinationSnapshot);

      const result = await invokeRpc(APPROVAL_RPC, {
        p_task_id: taskId,
        p_admin_profile_id: actor.id,
        p_approved_payload: payload.value,
        p_payload_jcs: payload.canonicalJcs,
        p_payload_version: requireNonEmpty(payloadVersion, "payloadVersion"),
        p_destination_jcs: destination.canonicalJcs,
        p_destination_snapshot_version: requireNonEmpty(
          destinationSnapshotVersion,
          "destinationSnapshotVersion",
        ),
      });

      const safeResult = result && typeof result === "object"
        ? Object.freeze({
            id: result.id ?? taskId,
            request_state: result.request_state ?? "approved",
            operational_status: result.operational_status ?? "queued",
            approved_by: result.approved_by ?? actor.id,
            approved_at: result.approved_at ?? null,
          })
        : Object.freeze({
            id: taskId,
            request_state: "approved",
            operational_status: "queued",
            approved_by: actor.id,
            approved_at: null,
          });

      return Object.freeze({
        result: safeResult,
        sourceAssessmentId: source.assessment.id,
        sourceOverrideId: source.override?.id ?? null,
      });
    },
  });
}

