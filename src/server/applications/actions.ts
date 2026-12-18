"use server";

import { revalidatePath } from "next/cache";

import { applicationStatuses, type ApplicationStatus } from "@/lib/applications/types";
import { requireActiveProfile } from "@/lib/auth/server";
import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";

export type ApplicationStatusActionState = {
  ok: boolean;
  message: string | null;
};

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const MAX_REASON_LENGTH = 1000;
const requiredReasonStatuses: readonly ApplicationStatus[] = ["rejected", "withdrawn", "on_hold"];

function textField(formData: FormData, name: string, maxLength: number): string {
  const value = formData.get(name);
  return typeof value === "string" ? value.trim().slice(0, maxLength) : "";
}

function isApplicationStatus(value: string): value is ApplicationStatus {
  return applicationStatuses.includes(value as ApplicationStatus);
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function validateRpcResult(value: unknown, applicationId: string, targetStatus: ApplicationStatus) {
  if (!Array.isArray(value) || value.length !== 1 || !isRecord(value[0])) throw new Error("Invalid status response");
  const result = value[0];
  if (result.application_id !== applicationId || typeof result.changed !== "boolean" || result.current_status !== targetStatus) throw new Error("Invalid status response");
  if (result.previous_status !== null && typeof result.previous_status !== "string") throw new Error("Invalid status response");
  if (result.history_id !== null && typeof result.history_id !== "string") throw new Error("Invalid status response");
  if (result.activity_log_id !== null && typeof result.activity_log_id !== "string") throw new Error("Invalid status response");
  return result.changed;
}

export async function changeApplicationStatus(
  _previousState: ApplicationStatusActionState,
  formData: FormData,
): Promise<ApplicationStatusActionState> {
  const { profile } = await requireActiveProfile();
  const applicationId = textField(formData, "applicationId", 100);
  const targetStatus = textField(formData, "status", 40);
  const changeReason = textField(formData, "changeReason", MAX_REASON_LENGTH);
  const withdrawalReason = textField(formData, "withdrawalReason", MAX_REASON_LENGTH);

  if (!UUID_PATTERN.test(applicationId)) return { ok: false, message: "The application identifier is invalid." };
  if (!isApplicationStatus(targetStatus)) return { ok: false, message: "Select a valid application status." };
  if (requiredReasonStatuses.includes(targetStatus) && !changeReason) return { ok: false, message: "A change reason is required for this status." };
  if (targetStatus === "withdrawn" && !withdrawalReason) return { ok: false, message: "A withdrawal reason is required." };
  if (targetStatus !== "withdrawn" && withdrawalReason) return { ok: false, message: "Withdrawal reason is only valid for withdrawn applications." };

  try {
    const client = createSupabasePrivilegedServerClient();
    const { data, error } = await client.rpc("change_application_status", {
      p_application_id: applicationId,
      p_new_status: targetStatus,
      p_changed_by: profile.id,
      p_change_reason: changeReason || null,
      p_withdrawal_reason: targetStatus === "withdrawn" ? withdrawalReason : null,
    });
    if (error) return { ok: false, message: "We could not update the application status." };
    const changed = validateRpcResult(data, applicationId, targetStatus);
    revalidatePath(`/dashboard/applications/${applicationId}`);
    revalidatePath("/dashboard/applications");
    return { ok: true, message: changed ? "Application status updated." : "The application already had that status." };
  } catch {
    return { ok: false, message: "We could not update the application status." };
  }
}
