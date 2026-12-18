import { notFound } from "next/navigation";
import { ApplicationHeader } from "@/components/applications/application-header";
import { ApplicationHistory } from "@/components/applications/application-history";
import { ApplicationStatusAction } from "@/components/applications/application-status-action";
import { ApplicationAssignmentAction } from "@/components/applications/application-assignment-action";
import { AssessmentDetails } from "@/components/applications/application-assessment-summary";
import { AppliedJobVersion } from "@/components/applications/applied-job-version";
import { CandidateSummary } from "@/components/applications/candidate-summary";
import { AppShell } from "@/components/shell/app-shell";
import { requireActiveProfile } from "@/lib/auth/server";
import { listActiveRecruiters } from "@/server/applications/recruiter-queries";
import { readDashboardApplication } from "@/server/applications/queries";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export default async function ApplicationDetailPage({ params }: { params: Promise<{ applicationId: string }> }) { const { profile } = await requireActiveProfile(); const { applicationId } = await params; if (!UUID.test(applicationId)) notFound(); const application = await readDashboardApplication(profile, applicationId); if (!application) notFound(); const recruiters = profile.role === "admin" ? await listActiveRecruiters() : null; return <AppShell profile={profile}><section aria-labelledby="application-heading" className="mx-auto max-w-5xl"><ApplicationHeader application={application} />{recruiters && <ApplicationAssignmentAction applicationId={application.application_id} assignedRecruiterId={application.assigned_recruiter?.id ?? null} recruiters={recruiters} />}<ApplicationStatusAction applicationId={application.application_id} currentStatus={application.status} /><div className="grid gap-6"><CandidateSummary candidate={application.candidate} /><AppliedJobVersion job={application.job} /><section className="rounded-lg border border-border bg-surface p-6 shadow-card"><h2 className="text-lg font-semibold text-brand-navy">Latest assessment</h2><div className="mt-5"><AssessmentDetails assessment={application.latest_assessment} /></div></section><ApplicationHistory statuses={application.status_history} assignments={application.assignment_history} /></div></section></AppShell>; }
