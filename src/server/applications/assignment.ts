"use server";

import { revalidatePath } from "next/cache";

import { requireAdmin } from "@/lib/auth/server";
import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const MAX_REASON_LENGTH = 1000;
const ASSIGNMENT_ERROR = "We could not update the application assignment.";

export type ApplicationAssignmentActionState = { ok: boolean; message: string | null };

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function requiredUuid(value: unknown): string {
  if (typeof value !== "string" || !UUID_PATTERN.test(value)) throw new Error(ASSIGNMENT_ERROR);
  return value;
}

function nullableUuid(value: unknown): string | null {
  if (value === null) return null;
  return requiredUuid(value);
}

function validateAssignmentResponse(value: unknown, applicationId: string, recruiterId: string | null): boolean {
  if (!Array.isArray(value) || value.length !== 1 || !isRecord(value[0])) throw new Error(ASSIGNMENT_ERROR);
  const result = value[0];
  if (result.application_id !== applicationId || typeof result.changed !== "boolean" || result.new_recruiter_id !== recruiterId) throw new Error(ASSIGNMENT_ERROR);
  nullableUuid(result.previous_recruiter_id);
  nullableUuid(result.history_id);
  nullableUuid(result.activity_log_id);
  if (typeof result.changed_at !== "string") throw new Error(ASSIGNMENT_ERROR);
  return result.changed;
}

function formText(formData: FormData, name: string, maxLength: number): string {
  const value = formData.get(name);
  return typeof value === "string" ? value.trim().slice(0, maxLength) : "";
}

export async function assignApplication(
  _previousState: ApplicationAssignmentActionState,
  formData: FormData,
): Promise<ApplicationAssignmentActionState> {
  const { profile } = await requireAdmin();
  const applicationId = formText(formData, "applicationId", 100);
  const recruiterValue = formText(formData, "recruiterId", 100);
  const rawReason = formData.get("reason");
  const normalizedReason = typeof rawReason === "string" ? rawReason.trim() : "";
  const reason = normalizedReason.slice(0, MAX_REASON_LENGTH);
  const recruiterId = recruiterValue || null;

  if (!UUID_PATTERN.test(applicationId)) return { ok: false, message: "The application identifier is invalid." };
  if (recruiterId !== null && !UUID_PATTERN.test(recruiterId)) return { ok: false, message: "The recruiter identifier is invalid." };
  if (typeof rawReason === "string" && rawReason.length > 0 && !normalizedReason) return { ok: false, message: "The reason must contain non-whitespace text." };

  try {
    const { data, error } = await createSupabasePrivilegedServerClient().rpc("assign_application", {
      p_application_id: applicationId,
      p_new_recruiter_id: recruiterId,
      p_changed_by: profile.id,
      p_reason: reason || null,
    });
    if (error) return { ok: false, message: ASSIGNMENT_ERROR };
    const changed = validateAssignmentResponse(data, applicationId, recruiterId);
    revalidatePath(`/dashboard/applications/${applicationId}`);
    revalidatePath("/dashboard/applications");
    return { ok: true, message: changed ? "Application assignment updated." : "The application already had that assignment." };
  } catch {
    return { ok: false, message: ASSIGNMENT_ERROR };
  }
}
