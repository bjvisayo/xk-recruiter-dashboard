"use client";

import { useActionState, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";

import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import type { AssessmentHistoryEntry, AssessmentOverride, AssessmentStatus } from "@/lib/applications/types";
import { createAssessmentOverride, type AssessmentOverrideActionState } from "@/server/applications/actions";

const initialState: AssessmentOverrideActionState = { ok: false, message: null };
const eligibleStatuses: readonly AssessmentStatus[] = ["completed", "needs_manual_review"];
const decisions = ["shortlist", "maybe", "review_for_rejection"] as const;

function label(value: string): string {
  return value.replaceAll("_", " ");
}

function date(value: string | null): string {
  return value ? new Date(value).toLocaleString() : "Unavailable";
}

function score(value: number | null): string {
  return value == null ? "Unavailable" : `${value}`;
}

export function ApplicationAssessmentHistory({ assessments }: { assessments: AssessmentHistoryEntry[] }) {
  const router = useRouter();
  const [selectedAssessmentId, setSelectedAssessmentId] = useState<string | null>(assessments[0]?.id ?? null);
  const [state, formAction, pending] = useActionState(createAssessmentOverride, initialState);
  const formRef = useRef<HTMLFormElement>(null);
  const handledSuccessRef = useRef(false);
  const requestKeysRef = useRef(new Map<string, string>());
  const selectedAssessment = assessments.find((assessment) => assessment.id === selectedAssessmentId) ?? assessments[0] ?? null;
  const canOverride = selectedAssessment ? eligibleStatuses.includes(selectedAssessment.status) : false;

  useEffect(() => {
    if (pending) {
      handledSuccessRef.current = false;
      return;
    }
    if (state.ok && !handledSuccessRef.current) {
      handledSuccessRef.current = true;
      formRef.current?.reset();
      if (selectedAssessment) requestKeysRef.current.delete(selectedAssessment.id);
      router.refresh();
    }
  }, [pending, router, selectedAssessment, state.ok]);

  if (!assessments.length) {
    return <section className="rounded-lg border border-border bg-surface p-6 shadow-card" aria-labelledby="assessment-history-heading"><h2 id="assessment-history-heading" className="text-lg font-semibold text-brand-navy">Assessment history</h2><p className="mt-4 text-sm text-muted-foreground">No assessments are available for this application.</p></section>;
  }

  return <section className="rounded-lg border border-border bg-surface p-6 shadow-card" aria-labelledby="assessment-history-heading">
    <div><h2 id="assessment-history-heading" className="text-lg font-semibold text-brand-navy">Assessment history</h2><p className="mt-1 text-sm text-muted-foreground">Review AI assessment results and any human decisions recorded for this application.</p></div>
    <div className="mt-5 grid gap-6 lg:grid-cols-[minmax(15rem,0.8fr)_minmax(0,1.6fr)]">
      <div className="space-y-2" aria-label="Assessments">
        {assessments.map((assessment) => <button key={assessment.id} type="button" aria-pressed={assessment.id === selectedAssessment?.id} onClick={() => setSelectedAssessmentId(assessment.id)} className={`w-full rounded-md border p-4 text-left transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-coral ${assessment.id === selectedAssessment?.id ? "border-brand-coral bg-brand-coral/5" : "border-border hover:border-brand-coral/60"}`}>
          <div className="flex items-start justify-between gap-3"><span className="font-semibold text-brand-navy">Assessment #{assessment.assessment_number}</span><span className="text-xs capitalize text-muted-foreground">{label(assessment.status)}</span></div>
          <dl className="mt-3 grid gap-2 text-xs text-muted-foreground"><div className="flex justify-between gap-3"><dt>AI recommendation</dt><dd className="font-medium text-foreground">{assessment.ai_recommendation ? label(assessment.ai_recommendation) : "Unavailable"}</dd></div><div className="flex justify-between gap-3"><dt>Score</dt><dd className="font-medium text-foreground">{score(assessment.calculated_overall_score)}</dd></div><div className="flex justify-between gap-3"><dt>Human review</dt><dd className="font-medium text-foreground">{assessment.requires_human_review ? "Required" : "Not required"}</dd></div><div className="flex justify-between gap-3"><dt>Created</dt><dd className="text-right font-medium text-foreground">{date(assessment.created_at)}</dd></div></dl>
        </button>)}
      </div>
      {selectedAssessment && <div className="min-w-0 border-t border-border pt-5 lg:border-l lg:border-t-0 lg:pl-6 lg:pt-0">
        <div className="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between"><div><p className="font-mono text-xs text-muted-foreground">Assessment #{selectedAssessment.assessment_number}</p><h3 className="mt-1 text-base font-semibold capitalize text-brand-navy">{label(selectedAssessment.status)}</h3></div><span className="text-sm font-medium text-muted-foreground">{selectedAssessment.requires_human_review ? "Human review required" : "Human review not required"}</span></div>
        <dl className="mt-5 grid gap-4 text-sm sm:grid-cols-2"><Detail label="AI recommendation" value={selectedAssessment.ai_recommendation ? label(selectedAssessment.ai_recommendation) : "Unavailable"} /><Detail label="Calculated score" value={score(selectedAssessment.calculated_overall_score)} /><Detail label="Provider disagreement" value={selectedAssessment.provider_calculated_disagreement ? "Yes" : "No"} /><Detail label="Provider / model" value={`${selectedAssessment.provider} / ${selectedAssessment.model_name}`} /><Detail label="Created" value={date(selectedAssessment.created_at)} /><Detail label="Started" value={date(selectedAssessment.started_at)} /><Detail label="Completed" value={date(selectedAssessment.completed_at)} /></dl>
        <OverrideHistory overrides={selectedAssessment.overrides} />
        {canOverride ? <form ref={formRef} action={formAction} onSubmit={(event) => { const assessmentId = selectedAssessment.id; const requestKey = requestKeysRef.current.get(assessmentId) ?? crypto.randomUUID(); requestKeysRef.current.set(assessmentId, requestKey); const requestKeyField = event.currentTarget.elements.namedItem("requestKey"); if (requestKeyField instanceof HTMLInputElement) requestKeyField.value = requestKey; }} className="mt-6 space-y-4 border-t border-border pt-5"><h4 className="text-sm font-semibold text-brand-navy">Record human assessment decision</h4><input type="hidden" name="assessmentId" value={selectedAssessment.id} /><input type="hidden" name="requestKey" value="" /><label className="block text-sm font-medium">Decision<select name="decision" defaultValue="" required disabled={pending} className="mt-2 flex h-10 w-full rounded-md border border-border bg-surface px-3 py-2 text-sm text-foreground"><option value="">Select a decision</option>{decisions.map((decision) => <option key={decision} value={decision}>{label(decision)}</option>)}</select></label><label className="block text-sm font-medium">Reason<span className="ml-1 text-destructive">*</span><Textarea name="reason" required maxLength={1000} disabled={pending} placeholder="Explain this assessment decision" className="mt-2" /></label><div className="flex flex-col gap-3 sm:flex-row sm:items-center"><Button type="submit" disabled={pending}>{pending ? "Saving…" : "Save decision"}</Button>{state.message && <p role={state.ok ? "status" : "alert"} className={state.ok ? "text-sm text-success" : "text-sm text-destructive"}>{state.message}</p>}</div></form> : <p className="mt-6 border-t border-border pt-5 text-sm text-muted-foreground">Human overrides are available only for completed assessments or assessments requiring manual review.</p>}
      </div>}
    </div>
  </section>;
}

function Detail({ label: detailLabel, value }: { label: string; value: string }) { return <div><dt className="text-xs text-muted-foreground">{detailLabel}</dt><dd className="mt-1 font-medium">{value}</dd></div>; }

function OverrideHistory({ overrides }: { overrides: AssessmentOverride[] }) { return <div className="mt-6 border-t border-border pt-5"><h4 className="text-sm font-semibold text-brand-navy">Human override history</h4>{overrides.length ? <ol className="mt-4 space-y-3">{overrides.map((override) => <li key={override.id} className="border-l-2 border-border pl-3 text-sm"><div className="flex flex-wrap justify-between gap-2"><span className="font-medium capitalize">{label(override.decision)}</span><time className="text-xs text-muted-foreground" dateTime={override.created_at}>{date(override.created_at)}</time></div><p className="mt-1 text-muted-foreground">{override.reason}</p><p className="mt-1 text-xs text-muted-foreground">Reviewed by {override.decided_by_full_name ?? "Staff reviewer"}</p></li>)}</ol> : <p className="mt-3 text-sm text-muted-foreground">No human overrides recorded.</p>}</div>; }
