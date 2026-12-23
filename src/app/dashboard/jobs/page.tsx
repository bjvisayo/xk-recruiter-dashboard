import { AppShell } from "@/components/shell/app-shell";
export const instant = false;

import { JobFilters } from "@/components/jobs/job-filters";
import { JobList } from "@/components/jobs/job-list";
import { JobPagination } from "@/components/jobs/job-pagination";
import Link from "next/link";
import { buttonVariants } from "@/components/ui/button";
import { requireActiveProfile } from "@/lib/auth/server";
import type { JobStatus } from "@/lib/jobs/types";
import { listDashboardJobs } from "@/server/jobs/queries";

const PAGE_SIZE = 25;
const statuses: readonly JobStatus[] = ["draft", "published", "paused", "closed", "archived"];
type JobsPageProps = { searchParams: Promise<{ search?: string; status?: string; page?: string }> };

function parsePage(value: string | undefined) { const page = Number(value); return Number.isSafeInteger(page) && page >= 1 && page <= 100000 ? page : 1; }

export default async function JobsPage({ searchParams }: JobsPageProps) {
  const { profile } = await requireActiveProfile();
  const params = await searchParams;
  const search = typeof params.search === "string" ? params.search.trim().slice(0, 200) : "";
  const status = statuses.includes(params.status as JobStatus) ? params.status as JobStatus : null;
  const page = parsePage(params.page);
  const returnParams = new URLSearchParams();
  if (search) returnParams.set("search", search);
  if (status) returnParams.set("status", status);
  if (page > 1) returnParams.set("page", String(page));
  const jobs = await listDashboardJobs(profile, { status, search: search || null, limit: PAGE_SIZE + 1, offset: (page - 1) * PAGE_SIZE });
  const hasNext = jobs.length > PAGE_SIZE;
  return <AppShell profile={profile}><section aria-labelledby="jobs-heading" className="mx-auto max-w-7xl"><div className="mb-8 flex flex-col gap-3 border-b border-border pb-8 sm:flex-row sm:items-start sm:justify-between"><div><p className="text-sm font-semibold text-brand-coral">Recruitment workspace</p><h1 id="jobs-heading" className="text-3xl font-semibold tracking-tight text-brand-navy sm:text-4xl">Jobs</h1><p className="max-w-2xl text-base leading-7 text-muted-foreground">Review active and historical job openings and their scoped application activity.</p></div>{profile.role === "admin" && <Link className={buttonVariants()} href="/dashboard/jobs/new">Create job</Link>}</div><JobFilters search={search} status={status} /><div className="mt-6"><JobList jobs={jobs.slice(0, PAGE_SIZE)} returnQuery={returnParams.toString()} /></div><JobPagination page={page} search={search} status={status} hasNext={hasNext} /></section></AppShell>;
}

