"use client";

import { useRouter } from "next/navigation";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import type { JobListItem } from "@/lib/jobs/types";
import { JobStatusBadge } from "./job-status-badge";

function isInteractiveTarget(target: EventTarget | null, currentTarget: EventTarget | null) {
  if (!(target instanceof HTMLElement) || !(currentTarget instanceof HTMLElement)) return false;
  const interactiveTarget = target.closest("a,button,input,select,textarea,[role='button'],[role='link']");
  return interactiveTarget !== null && interactiveTarget !== currentTarget;
}

function JobRow({ job, href }: { job: JobListItem; href: string }) {
  const router = useRouter();

  function openJob() {
    router.push(href);
  }

  return <TableRow
    role="link"
    tabIndex={0}
    aria-label={`Open job ${job.job_ref}`}
    onClick={(event) => {
      if (!isInteractiveTarget(event.target, event.currentTarget)) openJob();
    }}
    onKeyDown={(event) => {
      if (event.key === "Enter") {
        event.preventDefault();
        openJob();
      }
    }}
    className="cursor-pointer focus-visible:outline focus-visible:outline-2 focus-visible:outline-brand-coral focus-visible:outline-offset-[-2px]"
  >
    <TableCell className="whitespace-nowrap font-mono text-xs">{job.job_ref}</TableCell>
    <TableCell className="min-w-48 font-semibold">{job.title}</TableCell>
    <TableCell>{job.location ?? "—"}</TableCell>
    <TableCell>{job.employment_type ?? "—"}</TableCell>
    <TableCell><JobStatusBadge status={job.status} /></TableCell>
    <TableCell>{job.default_recruiter_name ?? "Unassigned"}</TableCell>
    <TableCell className="text-right tabular-nums">{job.application_count.toLocaleString()}</TableCell>
  </TableRow>;
}

export function JobList({ jobs, returnQuery = "" }: { jobs: JobListItem[]; returnQuery?: string }) {
  if (jobs.length === 0) return <div className="rounded-lg border border-dashed border-border bg-surface p-10 text-center"><h2 className="font-semibold text-brand-navy">No jobs found</h2><p className="mt-2 text-sm text-muted-foreground">Try changing the search or status filter.</p></div>;

  const jobHref = (jobId: string) => `/dashboard/jobs/${jobId}${returnQuery ? `?${returnQuery}` : ""}`;
  return <div className="rounded-lg border border-border bg-surface shadow-card"><Table><TableHeader><TableRow><TableHead>Reference</TableHead><TableHead>Job title</TableHead><TableHead>Location</TableHead><TableHead>Employment</TableHead><TableHead>Status</TableHead><TableHead>Default recruiter</TableHead><TableHead className="text-right">Applications</TableHead></TableRow></TableHeader><TableBody>{jobs.map((job) => <JobRow key={job.job_id} job={job} href={jobHref(job.job_id)} />)}</TableBody></Table></div>;
}
