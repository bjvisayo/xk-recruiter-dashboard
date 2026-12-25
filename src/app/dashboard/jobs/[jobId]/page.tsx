import Link from "next/link";
export const instant = false;

import { notFound } from "next/navigation";

import { JobDraftVersions } from "@/components/jobs/job-draft-versions";
import { CreateDraftVersionButton } from "@/components/jobs/create-draft-version-button";
import { JobStatusBadge } from "@/components/jobs/job-status-badge";
import { JobVersionDetails } from "@/components/jobs/job-version-details";
import { AppShell } from "@/components/shell/app-shell";
import { requireActiveProfile } from "@/lib/auth/server";
import { readDashboardJob } from "@/server/jobs/queries";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
type JobListSearchParams = { search?: string; status?: string; page?: string };
type JobDetailPageProps = { params: Promise<{ jobId: string }>; searchParams: Promise<JobListSearchParams> };

function jobListHref(searchParams: JobListSearchParams) {
  const params = new URLSearchParams();
  for (const key of ["search", "status", "page"] as const) {
    const value = searchParams[key];
    if (value) params.set(key, value);
  }
  const query = params.toString();
  return query ? `/dashboard/jobs?${query}` : "/dashboard/jobs";
}

export default async function JobDetailPage({ params, searchParams }: JobDetailPageProps) {
  const { profile } = await requireActiveProfile();
  const { jobId } = await params;
  const listSearchParams = await searchParams;
  if (!UUID_PATTERN.test(jobId)) notFound();
  const job = await readDashboardJob(profile, jobId);
  if (!job) notFound();
  return <AppShell profile={profile}><section aria-labelledby="job-heading" className="mx-auto max-w-5xl"><div className="mb-8 border-b border-border pb-8"><Link href={jobListHref(listSearchParams)} className="inline-flex rounded-md text-sm font-semibold text-brand-coral underline-offset-4 hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-coral focus-visible:ring-offset-2">← Back to Jobs</Link><div className="mt-5 flex flex-col gap-4 sm:flex-row sm:items-start sm:justify-between"><div><p className="font-mono text-sm text-muted-foreground">{job.job_ref}</p><h1 id="job-heading" className="mt-2 text-3xl font-semibold tracking-tight text-brand-navy">{job.title}</h1></div><JobStatusBadge status={job.status} /></div><dl className="mt-6 grid gap-4 text-sm sm:grid-cols-4"><div><dt className="text-muted-foreground">Department</dt><dd className="mt-1 font-medium text-foreground">{job.department ?? "—"}</dd></div><div><dt className="text-muted-foreground">Location</dt><dd className="mt-1 font-medium text-foreground">{job.location ?? "—"}</dd></div><div><dt className="text-muted-foreground">Employment type</dt><dd className="mt-1 font-medium text-foreground">{job.employment_type ?? "—"}</dd></div><div><dt className="text-muted-foreground">Applications</dt><dd className="mt-1 font-medium tabular-nums text-foreground">{job.application_count.toLocaleString()}</dd></div></dl><p className="mt-4 text-sm text-muted-foreground">Default recruiter: {job.default_recruiter_name ?? "Unassigned"}</p></div>{job.current_job_version ? <JobVersionDetails version={job.current_job_version} /> : <div className="rounded-lg border border-dashed border-border bg-surface p-6"><h2 className="font-semibold text-brand-navy">No published version</h2><p className="mt-2 text-sm text-muted-foreground">This job does not have a published version yet.</p></div>}{profile.role === "admin" && <div className="mt-8 space-y-5"><JobDraftVersions jobId={job.job_id} jobTitle={job.title} jobStatus={job.status} versions={job.draft_versions} />{job.current_job_version && <CreateDraftVersionButton jobId={job.job_id} />}</div>}</section></AppShell>;
}

