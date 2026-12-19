import { Badge } from "@/components/ui/badge";
import type { Assessment, DashboardApplication } from "@/lib/applications/types";

const display = (value: string | number | null | undefined) => value ?? "—";

export function ApplicationAssessmentSummary({ assessment }: { assessment: Pick<DashboardApplication, "latest_assessment_status" | "latest_assessment_recommendation" | "latest_calculated_score" | "latest_requires_human_review"> }) {
  if (!assessment.latest_assessment_status) return <p className="text-sm text-muted-foreground">No assessment available.</p>;

  const humanReview = assessment.latest_requires_human_review == null ? "—" : assessment.latest_requires_human_review ? "Required" : "Not required";

  return <dl className="grid min-w-[22rem] grid-cols-2 gap-x-5 gap-y-3">
    <div className="min-w-0">
      <dt className="text-xs text-muted-foreground">Status</dt>
      <dd className="mt-1 break-words font-medium">{assessment.latest_assessment_status}</dd>
    </div>
    <div className="min-w-0">
      <dt className="text-xs text-muted-foreground">AI recommendation</dt>
      <dd className="mt-1 break-words font-medium">{display(assessment.latest_assessment_recommendation)}</dd>
    </div>
    <div className="min-w-0">
      <dt className="text-xs text-muted-foreground">Calculated score</dt>
      <dd className="mt-1 font-medium">{display(assessment.latest_calculated_score)}</dd>
    </div>
    <div className="min-w-0">
      <dt className="text-xs text-muted-foreground">Human review</dt>
      <dd className="mt-1 font-medium">
        {humanReview === "—" ? humanReview : <Badge variant={assessment.latest_requires_human_review ? "warning" : "neutral"} className="whitespace-normal break-words text-left leading-4">{humanReview}</Badge>}
      </dd>
    </div>
  </dl>;
}

export function AssessmentDetails({ assessment }: { assessment: Assessment | null }) { if (!assessment) return <p className="text-sm text-muted-foreground">No assessment available.</p>; return <dl className="grid gap-4 sm:grid-cols-3"><div><dt className="text-xs text-muted-foreground">Status</dt><dd className="mt-1 font-medium">{assessment.status}</dd></div><div><dt className="text-xs text-muted-foreground">Provider / model</dt><dd className="mt-1 font-medium">{assessment.provider ?? "—"} / {assessment.model_name ?? "—"}</dd></div><div><dt className="text-xs text-muted-foreground">Calculated score</dt><dd className="mt-1 font-medium">{assessment.calculated_overall_score ?? "—"}</dd></div><div><dt className="text-xs text-muted-foreground">AI recommendation</dt><dd className="mt-1 font-medium">{assessment.ai_recommendation ?? "—"}</dd></div><div><dt className="text-xs text-muted-foreground">Human review</dt><dd className="mt-1 font-medium">{assessment.requires_human_review ? "Required" : "Not required"}</dd></div><div><dt className="text-xs text-muted-foreground">Provider disagreement</dt><dd className="mt-1 font-medium">{assessment.provider_calculated_disagreement ? "Yes" : "No"}</dd></div><div><dt className="text-xs text-muted-foreground">Evidence coverage</dt><dd className="mt-1 font-medium">{assessment.evidence_coverage_percent == null ? "—" : `${assessment.evidence_coverage_percent}%`}</dd></div><div><dt className="text-xs text-muted-foreground">Completed</dt><dd className="mt-1 font-medium">{assessment.completed_at ? new Date(assessment.completed_at).toLocaleString() : "—"}</dd></div></dl>; }
