import { AppShell } from "@/components/shell/app-shell";
export const instant = false;

import { ApplicationFilters } from "@/components/applications/application-filters";
import { ApplicationList } from "@/components/applications/application-list";
import { ApplicationPagination } from "@/components/applications/application-pagination";
import { applicationStatuses, type ApplicationStatus } from "@/lib/applications/types";
import { requireActiveProfile } from "@/lib/auth/server";
import { listDashboardJobs } from "@/server/jobs/queries";
import { listDashboardApplications } from "@/server/applications/queries";
const PAGE_SIZE = 25;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
type Props = { searchParams: Promise<{ search?: string; status?: string; jobId?: string; page?: string }> };
function parsePage(value?: string) { const page = Number(value); return Number.isSafeInteger(page) && page >= 1 && page <= 100000 ? page : 1; }
export default async function ApplicationsPage({ searchParams }: Props) { const { profile } = await requireActiveProfile(); const params = await searchParams; const search = typeof params.search === "string" ? params.search.trim().slice(0, 200) : ""; const status = applicationStatuses.includes(params.status as ApplicationStatus) ? params.status as ApplicationStatus : null; const jobId = typeof params.jobId === "string" && UUID.test(params.jobId) ? params.jobId : null; const page = parsePage(params.page); const returnParams = new URLSearchParams(); if (search) returnParams.set("search", search); if (status) returnParams.set("status", status); if (jobId) returnParams.set("jobId", jobId); if (page > 1) returnParams.set("page", String(page)); const [applications, jobs] = await Promise.all([listDashboardApplications(profile, { status, jobId, search: search || null, limit: PAGE_SIZE + 1, offset: (page - 1) * PAGE_SIZE }), listDashboardJobs(profile, { status: null, search: null, limit: 100, offset: 0 })]); return <AppShell profile={profile}><section aria-labelledby="applications-heading" className="mx-auto max-w-7xl"><div className="mb-8 flex flex-col gap-3 border-b border-border pb-8"><p className="text-sm font-semibold text-brand-coral">Recruitment workspace</p><h1 id="applications-heading" className="text-3xl font-semibold tracking-tight text-brand-navy sm:text-4xl">Applications</h1><p className="max-w-2xl text-base leading-7 text-muted-foreground">Review candidate applications, assessment signals and assignment context.</p></div><ApplicationFilters search={search} status={status} jobId={jobId} jobs={jobs} /><div className="mt-6"><ApplicationList applications={applications.slice(0, PAGE_SIZE)} returnQuery={returnParams.toString()} /></div><ApplicationPagination page={page} search={search} status={status} jobId={jobId} hasNext={applications.length > PAGE_SIZE} /></section></AppShell>; }
