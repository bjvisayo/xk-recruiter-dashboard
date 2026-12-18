import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import type { JobStatus } from "@/lib/jobs/types";

const statuses: Array<{ value: JobStatus; label: string }> = [{ value: "draft", label: "Draft" }, { value: "published", label: "Published" }, { value: "paused", label: "Paused" }, { value: "closed", label: "Closed" }, { value: "archived", label: "Archived" }];

export function JobFilters({ search, status }: { search: string; status: JobStatus | null }) {
  return <form method="get" action="/dashboard/jobs" className="flex flex-col gap-3 rounded-lg border border-border bg-surface p-4 shadow-card sm:flex-row sm:items-end"><label className="min-w-0 flex-1 text-sm font-medium text-foreground">Search jobs<Input name="search" defaultValue={search} placeholder="Search by title or reference" className="mt-2" /></label><label className="text-sm font-medium text-foreground">Status<select name="status" defaultValue={status ?? ""} className="mt-2 flex h-10 w-full rounded-md border border-border bg-surface px-3 py-2 text-sm text-foreground outline-none focus-visible:border-brand-coral focus-visible:ring-2 focus-visible:ring-brand-coral/25 sm:w-44"><option value="">All statuses</option>{statuses.map((item) => <option key={item.value} value={item.value}>{item.label}</option>)}</select></label><Button type="submit">Apply filters</Button></form>;
}

