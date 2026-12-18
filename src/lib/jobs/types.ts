export type JobStatus = "draft" | "published" | "paused" | "closed" | "archived";

export type JobListItem = {
  job_id: string;
  job_ref: string;
  title: string;
  department: string | null;
  location: string | null;
  employment_type: string | null;
  status: JobStatus;
  default_recruiter_id: string | null;
  default_recruiter_name: string | null;
  current_job_version_id: string | null;
  current_job_version_number: number | null;
  current_job_version_published_at: string | null;
  application_count: number;
};

export type JobCriterion = { id: string; criterion_key: string; label: string; description: string; weight: number; sort_order: number; is_required: boolean };
export type JobQuestion = { id: string; question_key: string; question_text: string; question_type: string; options: unknown; is_required: boolean; sort_order: number };

export type JobVersion = {
  id: string;
  version_number: number;
  title: string;
  department: string | null;
  location: string | null;
  employment_type: string | null;
  description: string;
  responsibilities: string | null;
  requirements: string;
  assessment_instructions: string | null;
  threshold_shortlist_min: number;
  threshold_maybe_min: number;
  min_evidence_coverage_percent: number | null;
  published_by: string | null;
  published_at: string | null;
  change_summary: string | null;
  created_at: string | null;
  updated_at: string | null;
  criteria: JobCriterion[];
  questions: JobQuestion[];
};

export type DashboardJob = {
  job_id: string;
  job_ref: string;
  title: string;
  department: string | null;
  location: string | null;
  employment_type: string | null;
  status: JobStatus;
  default_recruiter_id: string | null;
  default_recruiter_name: string | null;
  current_job_version: JobVersion | null;
  draft_versions: JobVersion[];
  application_count: number;
};

