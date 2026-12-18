import { Badge } from "@/components/ui/badge";
import type { JobStatus } from "@/lib/jobs/types";

const labels: Record<JobStatus, string> = { draft: "Draft", published: "Published", paused: "Paused", closed: "Closed", archived: "Archived" };
const variants: Record<JobStatus, "neutral" | "success" | "warning" | "destructive" | "info"> = { draft: "neutral", published: "success", paused: "warning", closed: "destructive", archived: "neutral" };

export function JobStatusBadge({ status }: { status: JobStatus }) { return <Badge variant={variants[status]}>{labels[status]}</Badge>; }

