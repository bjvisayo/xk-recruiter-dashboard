"use server";

import { revalidatePath } from "next/cache";

import { applicationStatuses, type ApplicationStatus } from "@/lib/applications/types";
import { requireActiveProfile } from "@/lib/auth/server";
import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";

export type ApplicationStatusActionState = {
  ok: boolean;
  message: string | null;
};

export type AssessmentOverrideActionState = {
  ok: boolean;
  message: string | null;
};

export type ApplicationDeletionActionState = {
  ok: boolean;
  message: string | null;
};

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const MAX_REASON_LENGTH = 1000;
const requiredReasonStatuses: readonly ApplicationStatus[] = ["rejected", "withdrawn", "on_hold"];
const assessmentOverrideDecisions = ["shortlist", "maybe", "review_for_rejection"] as const;
type AssessmentOverrideDecision = (typeof assessmentOverrideDecisions)[number];

function textField(formData: FormData, name: string, maxLength: number): string {
  const value = formData.get(name);
  return typeof value === "string" ? value.trim().slice(0, maxLength) : "";
}

function isApplicationStatus(value: string): value is ApplicationStatus {
  return applicationStatuses.includes(value as ApplicationStatus);
}

function isAssessmentOverrideDecision(value: string): value is AssessmentOverrideDecision {
  return assessmentOverrideDecisions.includes(value as AssessmentOverrideDecision);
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

function validateAssessmentOverrideResponse(value: unknown, assessmentId: string, decision: AssessmentOverrideDecision, reason: string, actorId: string) {
  if (!isRecord(value) || Array.isArray(value)) throw new Error("Invalid assessment override response");
  const result = value;
  if (!UUID_PATTERN.test(assessmentId) || result.id === undefined || typeof result.id !== "string" || !UUID_PATTERN.test(result.id)) throw new Error("Invalid assessment override response");
  if (result.assessment_id !== assessmentId || typeof result.application_id !== "string" || !UUID_PATTERN.test(result.application_id)) throw new Error("Invalid assessment override response");
  if (result.decision !== decision || result.reason !== reason || result.decided_by !== actorId || typeof result.created_at !== "string" || !Number.isFinite(Date.parse(result.created_at))) throw new Error("Invalid assessment override response");
  return { applicationId: result.application_id };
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

export async function createAssessmentOverride(
  _previousState: AssessmentOverrideActionState,
  formData: FormData,
): Promise<AssessmentOverrideActionState> {
  const { profile } = await requireActiveProfile();
  const assessmentId = textField(formData, "assessmentId", 100);
  const decision = textField(formData, "decision", 40);
  const reason = textField(formData, "reason", MAX_REASON_LENGTH);
  const requestKey = textField(formData, "requestKey", 100);

  if (!UUID_PATTERN.test(assessmentId)) return { ok: false, message: "The assessment identifier is invalid." };
  if (!UUID_PATTERN.test(requestKey)) return { ok: false, message: "The assessment request identifier is invalid." };
  if (!isAssessmentOverrideDecision(decision)) return { ok: false, message: "Select a valid assessment decision." };
  if (!reason) return { ok: false, message: "A reason is required for an assessment override." };

  try {
    const { data, error } = await createSupabasePrivilegedServerClient().rpc("create_assessment_override", {
      p_assessment_id: assessmentId,
      p_decision: decision,
      p_reason: reason,
      p_actor_id: profile.id,
      p_idempotency_key: requestKey,
    });
    if (error) return { ok: false, message: "We could not save the assessment override." };
    const result = validateAssessmentOverrideResponse(data, assessmentId, decision, reason, profile.id);
    revalidatePath(`/dashboard/applications/${result.applicationId}`);
    return { ok: true, message: "Assessment override saved. Retrying this submission is safe." };
  } catch {
    return { ok: false, message: "We could not save the assessment override." };
  }
}

export async function requestApplicationDeletion(
  _previousState: ApplicationDeletionActionState,
  formData: FormData,
): Promise<ApplicationDeletionActionState> {
  const { profile } = await requireActiveProfile();
  const applicationId = textField(formData, "applicationId", 100);
  const reason = textField(formData, "reason", 2000);
  const requestKey = textField(formData, "requestKey", 100);
  if (!UUID_PATTERN.test(applicationId)) return { ok: false, message: "The application identifier is invalid." };
  if (!UUID_PATTERN.test(requestKey)) return { ok: false, message: "The request identifier is invalid." };
  if (!reason) return { ok: false, message: "A deletion reason is required." };
  try {
    const { error } = await createSupabasePrivilegedServerClient().rpc("request_application_deletion", {
      p_application_id: applicationId, p_requester_profile_id: profile.id, p_reason: reason, p_request_idempotency_key: requestKey,
    });
    if (error) return { ok: false, message: "We could not submit the deletion request." };
    revalidatePath(`/dashboard/applications/${applicationId}`);
    revalidatePath("/dashboard/applications");
    revalidatePath("/dashboard/admin/deletions");
    return { ok: true, message: "Deletion request submitted for independent administrator approval." };
  } catch { return { ok: false, message: "We could not submit the deletion request." }; }
}

export async function decideApplicationDeletion(
  _previousState: ApplicationDeletionActionState,
  formData: FormData,
): Promise<ApplicationDeletionActionState> {
  const { profile } = await requireActiveProfile();
  if (profile.role !== "admin") return { ok: false, message: "Only administrators may decide deletion requests." };
  const requestId = textField(formData, "requestId", 100);
  const decision = textField(formData, "decision", 20);
  const reason = textField(formData, "reason", 2000);
  if (!UUID_PATTERN.test(requestId) || !["approved", "rejected"].includes(decision)) return { ok: false, message: "The deletion decision is invalid." };
  if (decision === "rejected" && !reason) return { ok: false, message: "A rejection reason is required." };
  try {
    const { error } = await createSupabasePrivilegedServerClient().rpc("decide_application_deletion", {
      p_request_id: requestId, p_admin_profile_id: profile.id, p_decision: decision, p_reason: reason || null,
    });
    if (error) return { ok: false, message: "We could not record the deletion decision." };
    revalidatePath("/dashboard/admin/deletions");
    revalidatePath("/dashboard/applications");
    return { ok: true, message: decision === "approved" ? "Deletion approved. The trusted executor will process it." : "Deletion request rejected." };
  } catch { return { ok: false, message: "We could not record the deletion decision." }; }
}

export async function cancelApplicationDeletion(
  _previousState: ApplicationDeletionActionState,
  formData: FormData,
): Promise<ApplicationDeletionActionState> {
  const { profile } = await requireActiveProfile();
  const requestId = textField(formData, "requestId", 100);
  const reason = textField(formData, "reason", 2000);
  if (!UUID_PATTERN.test(requestId) || !reason) return { ok: false, message: "A valid request and cancellation reason are required." };
  try {
    const { error } = await createSupabasePrivilegedServerClient().rpc("cancel_application_deletion", {
      p_request_id: requestId, p_actor_profile_id: profile.id, p_reason: reason,
    });
    if (error) return { ok: false, message: "We could not cancel the deletion request." };
    revalidatePath("/dashboard/admin/deletions");
    return { ok: true, message: "Deletion request cancelled." };
  } catch { return { ok: false, message: "We could not cancel the deletion request." }; }
}
