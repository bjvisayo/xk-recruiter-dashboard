import Link from "next/link";

import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import type { JobListItem } from "@/lib/jobs/types";
import { JobStatusBadge } from "./job-status-badge";

export function JobList({ jobs }: { jobs: JobListItem[] }) {
  if (jobs.length === 0) return <div className="rounded-lg border border-dashed border-border bg-surface p-10 text-center"><h2 className="font-semibold text-brand-navy">No jobs found</h2><p className="mt-2 text-sm text-muted-foreground">Try changing the search or status filter.</p></div>;
  return <div className="rounded-lg border border-border bg-surface shadow-card"><Table><TableHeader><TableRow><TableHead>Reference</TableHead><TableHead>Job title</TableHead><TableHead>Location</TableHead><TableHead>Employment</TableHead><TableHead>Status</TableHead><TableHead>Default recruiter</TableHead><TableHead className="text-right">Applications</TableHead><TableHead><span className="sr-only">Action</span></TableHead></TableRow></TableHeader><TableBody>{jobs.map((job) => <TableRow key={job.job_id}><TableCell className="whitespace-nowrap font-mono text-xs">{job.job_ref}</TableCell><TableCell className="min-w-48 font-semibold">{job.title}</TableCell><TableCell>{job.location ?? "—"}</TableCell><TableCell>{job.employment_type ?? "—"}</TableCell><TableCell><JobStatusBadge status={job.status} /></TableCell><TableCell>{job.default_recruiter_name ?? "Unassigned"}</TableCell><TableCell className="text-right tabular-nums">{job.application_count.toLocaleString()}</TableCell><TableCell className="text-right"><Link href={`/dashboard/jobs/${job.job_id}`} className="text-sm font-semibold text-brand-coral hover:text-brand-coral-dark focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-coral">View</Link></TableCell></TableRow>)}</TableBody></Table></div>;
}

