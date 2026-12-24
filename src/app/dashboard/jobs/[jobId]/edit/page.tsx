import Link from "next/link";
import { notFound } from "next/navigation";

import { JobEditorForm, type JobEditorInitial } from "@/components/jobs/job-editor-form";
import { AppShell } from "@/components/shell/app-shell";
import { requireAdmin } from "@/lib/auth/server";
import { listActiveRecruiters } from "@/server/applications/recruiter-queries";
import { readDashboardJob } from "@/server/jobs/queries";

export const instant = false;

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
type Props = { params: Promise<{ jobId: string }>; searchParams: Promise<{ versionId?: string }> };

export default async function EditJobPage({ params, searchParams }: Props) {
  const { profile } = await requireAdmin();
  const { jobId } = await params;
  const query = await searchParams;
  if (!UUID_PATTERN.test(jobId)) notFound();
  const job = await readDashboardJob(profile, jobId);
  if (!job) notFound();
  const versionId = typeof query.versionId === "string" && UUID_PATTERN.test(query.versionId) ? query.versionId : job.draft_versions[0]?.id;
  const version = job.draft_versions.find((item) => item.id === versionId);
  if (!version || version.published_at) notFound();
  const recruiters = await listActiveRecruiters();
  const initial: JobEditorInitial = { mode: "edit", jobId, versionId: version.id, defaultRecruiterId: job.default_recruiter_id, recruiters, version };
  return <AppShell profile={profile}><section aria-labelledby="edit-job-heading" className="mx-auto max-w-5xl"><div className="mb-8 border-b border-border pb-8"><Link href={`/dashboard/jobs/${jobId}`} className="text-sm font-semibold text-brand-coral hover:underline">← Back to Job</Link><h1 id="edit-job-heading" className="mt-5 text-3xl font-semibold tracking-tight text-brand-navy">Edit draft version {version.version_number}</h1><p className="mt-3 max-w-2xl text-base leading-7 text-muted-foreground">Published versions remain immutable. Changes here affect only this draft.</p></div><JobEditorForm initial={initial} /></section></AppShell>;
}
