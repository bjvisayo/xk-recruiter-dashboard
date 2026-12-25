"use server";

import { revalidatePath } from "next/cache";

import { requireAdmin } from "@/lib/auth/server";
import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const JOB_ERROR = "We could not save the job draft.";
const PUBLISH_ERROR = "We could not publish this job draft.";
const questionTypes = ["short_text", "long_text", "dropdown", "yes_no"] as const;
type QuestionType = (typeof questionTypes)[number];

export type JobActionState = {
  ok: boolean;
  message: string | null;
  jobId?: string;
  versionId?: string;
};

type DraftCriterionInput = {
  criterion_key: string;
  label: string;
  description: string;
  weight: number;
  sort_order: number;
  is_required: boolean;
};

type DraftQuestionInput = {
  question_key: string;
  question_text: string;
  question_type: QuestionType;
  options: unknown;
  is_required: boolean;
  sort_order: number;
};

function textField(formData: FormData, name: string, maxLength: number): string {
  const value = formData.get(name);
  return typeof value === "string" ? value.trim().slice(0, maxLength) : "";
}

function optionalTextField(formData: FormData, name: string, maxLength: number): string | null {
  const value = textField(formData, name, maxLength);
  return value || null;
}

function parseNumber(value: string, label: string, required = true): number | null {
  if (!value && !required) return null;
  if (!value) throw new Error(`${label} is required.`);
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed < 0 || parsed > 100) throw new Error(`${label} must be between 0 and 100.`);
  return parsed;
}

function parseJsonArray(formData: FormData, name: string): unknown[] {
  const value = formData.get(name);
  if (typeof value !== "string") throw new Error(`${name} is required.`);
  let parsed: unknown;
  try {
    parsed = JSON.parse(value);
  } catch {
    throw new Error(`${name} is invalid.`);
  }
  if (!Array.isArray(parsed)) throw new Error(`${name} must be an array.`);
  return parsed;
}

function record(value: unknown): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) throw new Error(JOB_ERROR);
  return value as Record<string, unknown>;
}

function requiredString(value: unknown, label: string, maxLength: number): string {
  if (typeof value !== "string") throw new Error(`${label} is required.`);
  const result = value.trim().slice(0, maxLength);
  if (!result) throw new Error(`${label} is required.`);
  return result;
}

function requiredNonNegativeNumber(value: unknown, label: string): number {
  if (value === null || value === undefined || (typeof value === "string" && value.trim() === "")) throw new Error(`${label} is required.`);
  const result = Number(value);
  if (!Number.isFinite(result) || result < 0) throw new Error(`${label} is invalid.`);
  return result;
}

function requiredSortOrder(value: unknown, label: string): number {
  const result = requiredNonNegativeNumber(value, label);
  if (!Number.isSafeInteger(result)) throw new Error(`${label} must be a non-negative integer.`);
  return result;
}

function normalizeCriteria(value: unknown[]): DraftCriterionInput[] {
  const keys = new Set<string>();
  return value.map((item, index) => {
    const criterion = record(item);
    const criterionKey = requiredString(criterion.criterion_key, `Criterion ${index + 1} key`, 120);
    if (keys.has(criterionKey)) throw new Error(`Criterion keys must be unique: ${criterionKey}.`);
    keys.add(criterionKey);
    const label = requiredString(criterion.label, `Criterion ${index + 1} label`, 200);
    const description = requiredString(criterion.description, `Criterion ${index + 1} description`, 2000);
    const weight = requiredNonNegativeNumber(criterion.weight, `Criterion ${index + 1} weight`);
    const sortOrder = requiredSortOrder(criterion.sort_order, `Criterion ${index + 1} sort order`);
    if (typeof criterion.is_required !== "boolean") throw new Error(`Criterion ${index + 1} required flag is invalid.`);
    return { criterion_key: criterionKey, label, description, weight, sort_order: sortOrder, is_required: criterion.is_required };
  });
}

function normalizeQuestions(value: unknown[]): DraftQuestionInput[] {
  const keys = new Set<string>();
  return value.map((item, index) => {
    const question = record(item);
    const questionKey = requiredString(question.question_key, `Question ${index + 1} key`, 120);
    if (keys.has(questionKey)) throw new Error(`Question keys must be unique: ${questionKey}.`);
    keys.add(questionKey);
    const questionText = requiredString(question.question_text, `Question ${index + 1} text`, 2000);
    if (typeof question.question_type !== "string" || !questionTypes.includes(question.question_type as QuestionType)) throw new Error(`Question ${index + 1} type is invalid.`);
    const sortOrder = requiredSortOrder(question.sort_order, `Question ${index + 1} sort order`);
    if (typeof question.is_required !== "boolean") throw new Error(`Question ${index + 1} required flag is invalid.`);
    let options = question.options ?? null;
    if (typeof options === "string") {
      if (!options.trim()) options = null;
      else {
        try { options = JSON.parse(options); } catch { throw new Error(`Question ${index + 1} options must be valid JSON.`); }
      }
    }
    const questionType = question.question_type as QuestionType;
    if (questionType === "dropdown") {
      if (!Array.isArray(options) || options.length === 0) throw new Error(`Question ${index + 1} dropdown options must be a non-empty JSON array.`);
      if (options.some((option) => typeof option !== "string" || !option.trim())) throw new Error(`Question ${index + 1} dropdown options must be non-empty strings.`);
    } else if (options !== null) {
      throw new Error(`Question ${index + 1} options are only valid for dropdown questions.`);
    }
    return { question_key: questionKey, question_text: questionText, question_type: questionType, options, is_required: question.is_required, sort_order: sortOrder };
  });
}

function parseDraftPayload(formData: FormData) {
  const title = requiredString(formData.get("title"), "Job title", 200);
  const description = requiredString(formData.get("description"), "Description", 10000);
  const requirements = requiredString(formData.get("requirements"), "Requirements", 10000);
  const shortlist = parseNumber(textField(formData, "thresholdShortlistMin", 20), "Shortlist threshold");
  const maybe = parseNumber(textField(formData, "thresholdMaybeMin", 20), "Maybe threshold");
  const evidence = parseNumber(textField(formData, "minEvidenceCoveragePercent", 20), "Evidence coverage", false);
  if (shortlist === null || maybe === null || maybe > shortlist) throw new Error("Maybe threshold cannot exceed the shortlist threshold.");
  return {
    title,
    department: optionalTextField(formData, "department", 200),
    location: optionalTextField(formData, "location", 200),
    employmentType: optionalTextField(formData, "employmentType", 120),
    description,
    responsibilities: optionalTextField(formData, "responsibilities", 10000),
    requirements,
    assessmentInstructions: optionalTextField(formData, "assessmentInstructions", 10000),
    thresholdShortlistMin: shortlist,
    thresholdMaybeMin: maybe,
    minEvidenceCoveragePercent: evidence,
    changeSummary: optionalTextField(formData, "changeSummary", 1000),
    criteria: normalizeCriteria(parseJsonArray(formData, "criteria")),
    questions: normalizeQuestions(parseJsonArray(formData, "questions")),
  };
}

function validateRpcResult(value: unknown): { jobId: string; versionId: string } {
  if (!Array.isArray(value) || value.length !== 1 || typeof value[0] !== "object" || value[0] === null) throw new Error(JOB_ERROR);
  const result = value[0] as Record<string, unknown>;
  if (typeof result.job_id !== "string" || !UUID_PATTERN.test(result.job_id) || typeof result.draft_version_id !== "string" || !UUID_PATTERN.test(result.draft_version_id) || !Number.isSafeInteger(Number(result.version_number))) throw new Error(JOB_ERROR);
  return { jobId: result.job_id, versionId: result.draft_version_id };
}

export async function createJob(
  _previousState: JobActionState,
  formData: FormData,
): Promise<JobActionState> {
  const { profile } = await requireAdmin();
  let payload: ReturnType<typeof parseDraftPayload>;
  let recruiterId: string;

  try {
    payload = parseDraftPayload(formData);
    recruiterId = textField(formData, "defaultRecruiterId", 100);
    if (recruiterId && !UUID_PATTERN.test(recruiterId)) return { ok: false, message: "The default recruiter identifier is invalid." };
  } catch (error) {
    return { ok: false, message: error instanceof Error && error.message !== JOB_ERROR ? error.message : JOB_ERROR };
  }

  try {
    const { data, error } = await createSupabasePrivilegedServerClient().rpc("create_job_with_draft", {
      p_actor_profile_id: profile.id,
      p_title: payload.title,
      p_department: payload.department,
      p_location: payload.location,
      p_employment_type: payload.employmentType,
      p_default_recruiter_id: recruiterId || null,
      p_description: payload.description,
      p_responsibilities: payload.responsibilities,
      p_requirements: payload.requirements,
      p_assessment_instructions: payload.assessmentInstructions,
      p_threshold_shortlist_min: payload.thresholdShortlistMin,
      p_threshold_maybe_min: payload.thresholdMaybeMin,
      p_min_evidence_coverage_percent: payload.minEvidenceCoveragePercent,
      p_criteria: payload.criteria,
      p_questions: payload.questions,
    });
    if (error) {
      console.error("Job creation RPC failed", {
        operation: "create_job_with_draft",
        message: error.message,
        code: error.code,
        details: error.details,
        hint: error.hint,
      });
      return { ok: false, message: JOB_ERROR };
    }
    const result = validateRpcResult(data);
    revalidatePath("/dashboard/jobs");
    revalidatePath(`/dashboard/jobs/${result.jobId}`);
    return { ok: true, message: "Job draft created.", ...result };
  } catch (error) {
    console.error("Unexpected job creation failure", {
      operation: "create_job_with_draft",
      error: error instanceof Error ? { name: error.name, message: error.message } : { type: typeof error },
    });
    return { ok: false, message: JOB_ERROR };
  }
}

export async function createJobDraftVersion(
  _previousState: JobActionState,
  formData: FormData,
): Promise<JobActionState> {
  const { profile } = await requireAdmin();
  const jobId = textField(formData, "jobId", 100);
  if (!UUID_PATTERN.test(jobId)) return { ok: false, message: "The job identifier is invalid." };
  try {
    const { data, error } = await createSupabasePrivilegedServerClient().rpc("create_job_draft_version", { p_actor_profile_id: profile.id, p_job_id: jobId });
    if (error) {
      console.error("Job draft version creation RPC failed", {
        operation: "create_job_draft_version",
        message: error.message,
        code: error.code,
        details: error.details,
        hint: error.hint,
      });
      return { ok: false, message: "We could not create a new job draft version." };
    }
    const result = validateRpcResult(data);
    revalidatePath("/dashboard/jobs");
    revalidatePath(`/dashboard/jobs/${jobId}`);
    return { ok: true, message: "Draft version created.", ...result };
  } catch (error) {
    console.error("Unexpected job draft version creation failure", {
      operation: "create_job_draft_version",
      error: error instanceof Error ? { name: error.name, message: error.message } : { name: "UnknownError", message: "Non-Error exception" },
    });
    return { ok: false, message: "We could not create a new job draft version." };
  }
}

export async function updateJobDraftVersion(
  _previousState: JobActionState,
  formData: FormData,
): Promise<JobActionState> {
  const { profile } = await requireAdmin();
  const versionId = textField(formData, "versionId", 100);
  if (!UUID_PATTERN.test(versionId)) return { ok: false, message: "The draft version identifier is invalid." };
  try {
    const payload = parseDraftPayload(formData);
    const { data, error } = await createSupabasePrivilegedServerClient().rpc("update_job_draft_version", {
      p_actor_profile_id: profile.id,
      p_job_version_id: versionId,
      p_title: payload.title,
      p_department: payload.department,
      p_location: payload.location,
      p_employment_type: payload.employmentType,
      p_description: payload.description,
      p_responsibilities: payload.responsibilities,
      p_requirements: payload.requirements,
      p_assessment_instructions: payload.assessmentInstructions,
      p_threshold_shortlist_min: payload.thresholdShortlistMin,
      p_threshold_maybe_min: payload.thresholdMaybeMin,
      p_min_evidence_coverage_percent: payload.minEvidenceCoveragePercent,
      p_change_summary: payload.changeSummary,
      p_criteria: payload.criteria,
      p_questions: payload.questions,
    });
    if (error) {
      console.error("Job draft update RPC failed", {
        operation: "update_job_draft_version",
        message: error.message,
        code: error.code,
        details: error.details,
        hint: error.hint,
      });
      return { ok: false, message: JOB_ERROR };
    }
    const result = validateRpcResult(data);
    revalidatePath(`/dashboard/jobs/${result.jobId}`);
    revalidatePath(`/dashboard/jobs/${result.jobId}/edit`);
    revalidatePath("/dashboard/jobs");
    return { ok: true, message: "Job draft saved.", ...result };
  } catch (error) {
    console.error("Unexpected job draft update failure", {
      operation: "update_job_draft_version",
      error: error instanceof Error ? { name: error.name, message: error.message } : { name: "UnknownError", message: "Non-Error exception" },
    });
    return { ok: false, message: error instanceof Error && error.message !== JOB_ERROR ? error.message : JOB_ERROR };
  }
}

export async function publishJobVersion(
  _previousState: JobActionState,
  formData: FormData,
): Promise<JobActionState> {
  const { profile } = await requireAdmin();
  const jobId = textField(formData, "jobId", 100);
  const versionId = textField(formData, "versionId", 100);

  if (!UUID_PATTERN.test(jobId)) return { ok: false, message: "The job identifier is invalid." };
  if (!UUID_PATTERN.test(versionId)) return { ok: false, message: "The draft version identifier is invalid." };

  try {
    const { data, error } = await createSupabasePrivilegedServerClient().rpc("publish_job_version", {
      p_job_version_id: versionId,
      p_actor_profile_id: profile.id,
    });
    if (error) {
      console.error("Job version publication RPC failed", { operation: "publish_job_version", jobId, versionId, message: error.message, code: error.code, details: error.details, hint: error.hint });
      return { ok: false, message: PUBLISH_ERROR };
    }
    if (typeof data !== "string" || data.toLowerCase() !== versionId.toLowerCase()) {
      console.error("Job version publication RPC returned an invalid result", { operation: "publish_job_version", jobId, versionId, resultType: typeof data });
      return { ok: false, message: PUBLISH_ERROR };
    }
    revalidatePath("/dashboard/jobs");
    revalidatePath(`/dashboard/jobs/${jobId}`);
    return { ok: true, message: "Job draft published.", jobId, versionId };
  } catch (error) {
    console.error("Unexpected job version publication failure", { operation: "publish_job_version", jobId, versionId, error: error instanceof Error ? { name: error.name, message: error.message } : { type: typeof error } });
    return { ok: false, message: PUBLISH_ERROR };
  }
}
