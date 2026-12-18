import "server-only";

import type { Profile } from "@/lib/auth/server";
import type { DashboardMetrics } from "@/lib/dashboard/types";
import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";

const DASHBOARD_METRICS_ERROR = "Dashboard metrics are temporarily unavailable.";

type DashboardMetricsRpcRow = Partial<Record<keyof DashboardMetrics, unknown>>;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function normalizeCount(value: unknown): number {
  const count = typeof value === "number"
    ? value
    : typeof value === "string" && value.trim() !== ""
      ? Number(value)
      : NaN;

  if (!Number.isSafeInteger(count) || count < 0) {
    throw new Error(DASHBOARD_METRICS_ERROR);
  }

  return count;
}

function parseDashboardMetrics(value: unknown): DashboardMetrics {
  if (!Array.isArray(value) || value.length !== 1 || !isRecord(value[0])) {
    throw new Error(DASHBOARD_METRICS_ERROR);
  }

  const row = value[0] as DashboardMetricsRpcRow;

  return {
    total_applications: normalizeCount(row.total_applications),
    applications_awaiting_screening: normalizeCount(row.applications_awaiting_screening),
    completed_ai_assessments: normalizeCount(row.completed_ai_assessments),
    shortlisted_applications: normalizeCount(row.shortlisted_applications),
    applications_awaiting_human_review: normalizeCount(row.applications_awaiting_human_review),
  };
}

export async function readDashboardMetrics(profile: Profile): Promise<DashboardMetrics> {
  const supabase = createSupabasePrivilegedServerClient();
  const { data, error } = await supabase.rpc("read_dashboard_metrics", {
    p_actor_profile_id: profile.id,
  });

  if (error) {
    throw new Error(DASHBOARD_METRICS_ERROR);
  }

  return parseDashboardMetrics(data);
}

