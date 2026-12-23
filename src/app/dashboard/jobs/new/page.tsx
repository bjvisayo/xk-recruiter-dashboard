import Link from "next/link";

import { JobEditorForm, type JobEditorInitial } from "@/components/jobs/job-editor-form";
import { AppShell } from "@/components/shell/app-shell";
import { requireAdmin } from "@/lib/auth/server";
import { listActiveRecruiters } from "@/server/applications/recruiter-queries";

export const instant = false;

export default async function NewJobPage() {
  const { profile } = await requireAdmin();
  const recruiters = await listActiveRecruiters();
  const initial: JobEditorInitial = {
    mode: "create",
    recruiters,
    version: {
      title: "",
      department: null,
      location: null,
      employment_type: null,
      description: "",
      responsibilities: null,
      requirements: "",
      assessment_instructions: null,
      threshold_shortlist_min: 75,
      threshold_maybe_min: 45,
      min_evidence_coverage_percent: null,
      change_summary: null,
      criteria: [],
      questions: [],
    },
  };

  return <AppShell profile={profile}><section aria-labelledby="new-job-heading" className="mx-auto max-w-5xl"><div className="mb-8 border-b border-border pb-8"><Link href="/dashboard/jobs" className="text-sm font-semibold text-brand-coral hover:underline">← Back to Jobs</Link><h1 id="new-job-heading" className="mt-5 text-3xl font-semibold tracking-tight text-brand-navy">Create job</h1><p className="mt-3 max-w-2xl text-base leading-7 text-muted-foreground">Create a draft job and its first editable version. Publishing is a separate workflow.</p></div><JobEditorForm initial={initial} /></section></AppShell>;
}
