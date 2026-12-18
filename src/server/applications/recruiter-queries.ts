import "server-only";

import { requireAdmin } from "@/lib/auth/server";
import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";

const RECRUITERS_ERROR = "Active recruiters are temporarily unavailable.";
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export type ActiveRecruiter = { id: string; full_name: string; email: string };

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function parseRecruiters(value: unknown): ActiveRecruiter[] {
  if (!Array.isArray(value)) throw new Error(RECRUITERS_ERROR);
  return value.map((item) => {
    if (!isRecord(item) || typeof item.recruiter_id !== "string" || !UUID_PATTERN.test(item.recruiter_id) || typeof item.full_name !== "string" || !item.full_name.trim() || typeof item.email !== "string" || !item.email.trim()) throw new Error(RECRUITERS_ERROR);
    return { id: item.recruiter_id, full_name: item.full_name, email: item.email };
  });
}

export async function listActiveRecruiters(): Promise<ActiveRecruiter[]> {
  const { profile } = await requireAdmin();
  try {
    const { data, error } = await createSupabasePrivilegedServerClient().rpc("list_active_recruiters", { p_actor_profile_id: profile.id });
    if (error) throw new Error(RECRUITERS_ERROR);
    return parseRecruiters(data);
  } catch {
    throw new Error(RECRUITERS_ERROR);
  }
}
