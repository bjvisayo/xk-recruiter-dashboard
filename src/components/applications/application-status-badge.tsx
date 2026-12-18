import { Badge } from "@/components/ui/badge";
import type { ApplicationStatus } from "@/lib/applications/types";
const labels: Record<ApplicationStatus, string> = { new: "New", screening: "Screening", shortlisted: "Shortlisted", interview_scheduled: "Interview scheduled", interviewed: "Interviewed", hired: "Hired", rejected: "Rejected", on_hold: "On hold", withdrawn: "Withdrawn" };
export function ApplicationStatusBadge({ status }: { status: ApplicationStatus }) { const variant = status === "hired" || status === "shortlisted" ? "success" : status === "rejected" || status === "withdrawn" ? "destructive" : status === "on_hold" ? "warning" : "info"; return <Badge variant={variant}>{labels[status]}</Badge>; }
