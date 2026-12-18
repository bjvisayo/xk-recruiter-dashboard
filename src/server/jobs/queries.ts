import "server-only";

import type { Profile } from "@/lib/auth/server";
import type { DashboardJob, JobCriterion, JobListItem, JobQuestion, JobStatus, JobVersion } from "@/lib/jobs/types";
import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";

const JOBS_ERROR = "Jobs are temporarily unavailable.";
const JOB_STATUSES: readonly JobStatus[] = ["draft", "published", "paused", "closed", "archived"];
type RpcRecord = Record<string, unknown>;

function isRecord(value: unknown): value is RpcRecord { return typeof value === "object" && value !== null; }
function requiredString(value: unknown): string { if (typeof value !== "string" || value.trim() === "") throw new Error(JOBS_ERROR); return value; }
function nullableString(value: unknown): string | null { if (value === null || value === undefined) return null; if (typeof value !== "string") throw new Error(JOBS_ERROR); return value; }
function safeInteger(value: unknown, allowNull = false): number | null { if (allowNull && (value === null || value === undefined)) return null; const result = typeof value === "number" ? value : typeof value === "string" && value.trim() !== "" ? Number(value) : NaN; if (!Number.isSafeInteger(result) || result < 0) throw new Error(JOBS_ERROR); return result; }
function safeNumber(value: unknown, allowNull = false): number | null { if (allowNull && (value === null || value === undefined)) return null; const result = typeof value === "number" ? value : typeof value === "string" && value.trim() !== "" ? Number(value) : NaN; if (!Number.isFinite(result)) throw new Error(JOBS_ERROR); return result; }
function parseStatus(value: unknown): JobStatus { if (typeof value === "string" && JOB_STATUSES.includes(value as JobStatus)) return value as JobStatus; throw new Error(JOBS_ERROR); }

function parseCriterion(value: unknown): JobCriterion {
  if (!isRecord(value) || typeof value.is_required !== "boolean") throw new Error(JOBS_ERROR);
  return { id: requiredString(value.id), criterion_key: requiredString(value.criterion_key), label: requiredString(value.label), description: requiredString(value.description), weight: safeNumber(value.weight) as number, sort_order: safeInteger(value.sort_order) as number, is_required: value.is_required };
}

function parseQuestion(value: unknown): JobQuestion {
  if (!isRecord(value) || typeof value.is_required !== "boolean") throw new Error(JOBS_ERROR);
  return { id: requiredString(value.id), question_key: requiredString(value.question_key), question_text: requiredString(value.question_text), question_type: requiredString(value.question_type), options: value.options ?? null, is_required: value.is_required, sort_order: safeInteger(value.sort_order) as number };
}

function parseVersion(value: unknown): JobVersion {
  if (!isRecord(value) || !Array.isArray(value.criteria) || !Array.isArray(value.questions)) throw new Error(JOBS_ERROR);
  return {
    id: requiredString(value.id), version_number: safeInteger(value.version_number) as number, title: requiredString(value.title), department: nullableString(value.department), location: nullableString(value.location), employment_type: nullableString(value.employment_type), description: requiredString(value.description), responsibilities: nullableString(value.responsibilities), requirements: requiredString(value.requirements), assessment_instructions: nullableString(value.assessment_instructions), threshold_shortlist_min: safeNumber(value.threshold_shortlist_min) as number, threshold_maybe_min: safeNumber(value.threshold_maybe_min) as number, min_evidence_coverage_percent: safeNumber(value.min_evidence_coverage_percent, true), published_by: nullableString(value.published_by), published_at: nullableString(value.published_at), change_summary: nullableString(value.change_summary), created_at: nullableString(value.created_at), updated_at: nullableString(value.updated_at), criteria: value.criteria.map(parseCriterion), questions: value.questions.map(parseQuestion),
  };
}

function parseJobListItem(value: unknown): JobListItem {
  if (!isRecord(value)) throw new Error(JOBS_ERROR);
  return { job_id: requiredString(value.job_id), job_ref: requiredString(value.job_ref), title: requiredString(value.title), department: nullableString(value.department), location: nullableString(value.location), employment_type: nullableString(value.employment_type), status: parseStatus(value.status), default_recruiter_id: nullableString(value.default_recruiter_id), default_recruiter_name: nullableString(value.default_recruiter_name), current_job_version_id: nullableString(value.current_job_version_id), current_job_version_number: safeInteger(value.current_job_version_number, true), current_job_version_published_at: nullableString(value.current_job_version_published_at), application_count: safeInteger(value.application_count) as number };
}

function parseDashboardJob(value: unknown): DashboardJob {
  if (!isRecord(value) || !Array.isArray(value.draft_versions)) throw new Error(JOBS_ERROR);
  return { job_id: requiredString(value.job_id), job_ref: requiredString(value.job_ref), title: requiredString(value.title), department: nullableString(value.department), location: nullableString(value.location), employment_type: nullableString(value.employment_type), status: parseStatus(value.status), default_recruiter_id: nullableString(value.default_recruiter_id), default_recruiter_name: nullableString(value.default_recruiter_name), current_job_version: value.current_job_version === null ? null : parseVersion(value.current_job_version), draft_versions: value.draft_versions.map(parseVersion), application_count: safeInteger(value.application_count) as number };
}

export type ListDashboardJobsOptions = { status: JobStatus | null; search: string | null; limit: number; offset: number };

export async function listDashboardJobs(profile: Profile, options: ListDashboardJobsOptions): Promise<JobListItem[]> {
  const client = createSupabasePrivilegedServerClient();
  const { data, error } = await client.rpc("list_dashboard_jobs", { p_actor_profile_id: profile.id, p_status: options.status, p_search: options.search, p_limit: options.limit, p_offset: options.offset });
  if (error || !Array.isArray(data)) throw new Error(JOBS_ERROR);
  return data.map(parseJobListItem);
}

export async function readDashboardJob(profile: Profile, jobId: string): Promise<DashboardJob | null> {
  const client = createSupabasePrivilegedServerClient();
  const { data, error } = await client.rpc("read_dashboard_job", { p_actor_profile_id: profile.id, p_job_id: jobId });
  if (error) throw new Error(JOBS_ERROR);
  if (!Array.isArray(data) || data.length > 1) throw new Error(JOBS_ERROR);
  return data.length === 0 ? null : parseDashboardJob(data[0]);
}

