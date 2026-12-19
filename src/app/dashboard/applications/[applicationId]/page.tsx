export const instant = false;

import { notFound } from "next/navigation";
import { ApplicationHeader } from "@/components/applications/application-header";
import { ApplicationHistory } from "@/components/applications/application-history";
import { ApplicationStatusAction } from "@/components/applications/application-status-action";
import { ApplicationAssignmentAction } from "@/components/applications/application-assignment-action";
import { ApplicationAssessmentHistory } from "@/components/applications/application-assessment-history";
import { AppliedJobVersion } from "@/components/applications/applied-job-version";
import { CandidateSummary } from "@/components/applications/candidate-summary";
import { AppShell } from "@/components/shell/app-shell";
import { requireActiveProfile } from "@/lib/auth/server";
import { listActiveRecruiters } from "@/server/applications/recruiter-queries";
import { readDashboardApplication } from "@/server/applications/queries";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
type ApplicationListSearchParams = { search?: string; status?: string; jobId?: string; page?: string };
function applicationListHref(searchParams: ApplicationListSearchParams) { const params = new URLSearchParams(); for (const key of ["search", "status", "jobId", "page"] as const) { const value = searchParams[key]; if (value) params.set(key, value); } const query = params.toString(); return query ? `/dashboard/applications?${query}` : "/dashboard/applications"; }
export default async function ApplicationDetailPage({ params, searchParams }: { params: Promise<{ applicationId: string }>; searchParams: Promise<ApplicationListSearchParams> }) { const { profile } = await requireActiveProfile(); const { applicationId } = await params; const listSearchParams = await searchParams; if (!UUID.test(applicationId)) notFound(); const application = await readDashboardApplication(profile, applicationId); if (!application) notFound(); const recruiters = profile.role === "admin" ? await listActiveRecruiters() : null; return <AppShell profile={profile}><section aria-labelledby="application-heading" className="mx-auto max-w-5xl"><ApplicationHeader application={application} backHref={applicationListHref(listSearchParams)} />{recruiters && <ApplicationAssignmentAction applicationId={application.application_id} assignedRecruiterId={application.assigned_recruiter?.id ?? null} recruiters={recruiters} />}<ApplicationStatusAction applicationId={application.application_id} currentStatus={application.status} /><div className="grid gap-6"><CandidateSummary candidate={application.candidate} /><AppliedJobVersion job={application.job} /><ApplicationAssessmentHistory assessments={application.assessment_history} /><ApplicationHistory statuses={application.status_history} assignments={application.assignment_history} /></div></section></AppShell>; }
