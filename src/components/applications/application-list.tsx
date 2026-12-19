"use client";

import { useRouter } from "next/navigation";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import type { DashboardApplication } from "@/lib/applications/types";
import { ApplicationAssessmentSummary } from "./application-assessment-summary";
import { ApplicationStatusBadge } from "./application-status-badge";

function isInteractiveTarget(target: EventTarget | null, currentTarget: EventTarget | null) {
  if (!(target instanceof HTMLElement) || !(currentTarget instanceof HTMLElement)) return false;
  const interactiveTarget = target.closest("a,button,input,select,textarea,[role='button'],[role='link']");
  return interactiveTarget !== null && interactiveTarget !== currentTarget;
}

function ApplicationRow({ application, href }: { application: DashboardApplication; href: string }) {
  const router = useRouter();

  function openApplication() {
    router.push(href);
  }

  return <TableRow
    role="link"
    tabIndex={0}
    aria-label={`Open application ${application.application_ref}`}
    onClick={(event) => {
      if (!isInteractiveTarget(event.target, event.currentTarget)) openApplication();
    }}
    onKeyDown={(event) => {
      if (event.key === "Enter") {
        event.preventDefault();
        openApplication();
      }
    }}
    className="cursor-pointer focus-visible:outline focus-visible:outline-2 focus-visible:outline-brand-coral focus-visible:outline-offset-[-2px]"
  >
    <TableCell className="whitespace-nowrap font-mono text-xs">{application.application_ref}</TableCell>
    <TableCell className="whitespace-nowrap text-xs">{new Date(application.created_at).toLocaleDateString()}</TableCell>
    <TableCell className="break-words"><div className="font-semibold">{application.candidate_first_name} {application.candidate_last_name}</div><div className="break-words text-xs text-muted-foreground">{application.candidate_email}</div></TableCell>
    <TableCell className="break-words"><div className="font-semibold">{application.job_title}</div><div className="break-words font-mono text-xs text-muted-foreground">{application.job_ref}</div></TableCell>
    <TableCell className="break-words"><ApplicationStatusBadge status={application.status} /></TableCell>
    <TableCell className="break-words">{application.assigned_recruiter_name ?? "Unassigned"}</TableCell>
    <TableCell className="min-w-[22rem] px-0 align-top"><ApplicationAssessmentSummary assessment={application} /></TableCell>
  </TableRow>;
}

export function ApplicationList({ applications, returnQuery = "" }: { applications: DashboardApplication[]; returnQuery?: string }) {
  if (!applications.length) return <div className="rounded-lg border border-dashed border-border bg-surface p-10 text-center"><h2 className="font-semibold text-brand-navy">No applications found</h2><p className="mt-2 text-sm text-muted-foreground">Try changing the search or filters.</p></div>;

  const applicationHref = (applicationId: string) => `/dashboard/applications/${applicationId}${returnQuery ? `?${returnQuery}` : ""}`;
  return <div className="rounded-lg border border-border bg-surface shadow-card"><Table className="table-fixed [&_th]:px-1 [&_td]:px-1"><colgroup><col className="w-[7rem]" /><col className="w-[6rem]" /><col className="w-[6.5rem]" /><col className="w-[6.5rem]" /><col className="w-[5.5rem]" /><col className="w-[5rem]" /><col className="w-[22rem]" /></colgroup><TableHeader><TableRow><TableHead>Application</TableHead><TableHead className="whitespace-nowrap">Submitted</TableHead><TableHead>Candidate</TableHead><TableHead>Job</TableHead><TableHead>Status</TableHead><TableHead>Recruiter</TableHead><TableHead className="min-w-[22rem] px-0">Assessment</TableHead></TableRow></TableHeader><TableBody>{applications.map((application) => <ApplicationRow key={application.application_id} application={application} href={applicationHref(application.application_id)} />)}</TableBody></Table></div>;
}
