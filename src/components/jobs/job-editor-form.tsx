"use client";

import { useActionState, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";

import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import type { JobCriterion, JobQuestion, JobVersion } from "@/lib/jobs/types";
import { createJob, updateJobDraftVersion, type JobActionState } from "@/server/jobs/actions";

type EditorCriterion = Omit<JobCriterion, "id" | "weight" | "sort_order"> & { id: string; weight: string; sort_order: string };
type EditorQuestion = Omit<JobQuestion, "id" | "options" | "sort_order"> & { id: string; options: string; sort_order: string };

export type JobEditorInitial = {
  mode: "create" | "edit";
  jobId?: string;
  versionId?: string;
  defaultRecruiterId?: string | null;
  recruiters: Array<{ id: string; full_name: string; email: string }>;
  version: Pick<JobVersion, "title" | "department" | "location" | "employment_type" | "description" | "responsibilities" | "requirements" | "assessment_instructions" | "threshold_shortlist_min" | "threshold_maybe_min" | "min_evidence_coverage_percent" | "change_summary" | "criteria" | "questions">;
};

const emptyState: JobActionState = { ok: false, message: null };

function toCriterion(value: JobCriterion, index: number): EditorCriterion {
  return { ...value, id: value.id || `criterion-${index}`, weight: String(value.weight), sort_order: String(value.sort_order) };
}

function toQuestion(value: JobQuestion, index: number): EditorQuestion {
  return { ...value, id: value.id || `question-${index}`, options: value.options == null ? "" : JSON.stringify(value.options), sort_order: String(value.sort_order) };
}

export function JobEditorForm({ initial }: { initial: JobEditorInitial }) {
  const router = useRouter();
  const action = initial.mode === "create" ? createJob : updateJobDraftVersion;
  const [state, formAction, pending] = useActionState(action, emptyState);
  const formRef = useRef<HTMLFormElement>(null);
  const submittedScalarValues = useRef<Record<string, string> | null>(null);
  const handledSuccess = useRef(false);
  const [criteria, setCriteria] = useState(() => initial.version.criteria.map(toCriterion));
  const [questions, setQuestions] = useState(() => initial.version.questions.map(toQuestion));

  useEffect(() => {
    if (state.ok && state.jobId && !handledSuccess.current) {
      handledSuccess.current = true;
      router.replace(`/dashboard/jobs/${state.jobId}`);
    }
    if (!state.ok && state.message && submittedScalarValues.current) {
      const form = formRef.current;
      if (form) {
        for (const [name, value] of Object.entries(submittedScalarValues.current)) {
          const control = form.elements.namedItem(name);
          if (control instanceof HTMLInputElement || control instanceof HTMLTextAreaElement || control instanceof HTMLSelectElement) {
            control.value = value;
          }
        }
      }
    }
  }, [router, state]);

  function updateCriterion(id: string, field: keyof EditorCriterion, value: string | boolean) {
    setCriteria((items) => items.map((item) => item.id === id ? { ...item, [field]: value } : item));
  }

  function updateQuestion(id: string, field: keyof EditorQuestion, value: string | boolean) {
    setQuestions((items) => items.map((item) => item.id === id ? { ...item, [field]: value } : item));
  }

  return <form ref={formRef} action={formAction} onSubmit={(event) => {
    const form = event.currentTarget;
    const names = ["defaultRecruiterId", "title", "department", "location", "employmentType", "description", "responsibilities", "requirements", "assessmentInstructions", "thresholdShortlistMin", "thresholdMaybeMin", "minEvidenceCoveragePercent", "changeSummary"];
    submittedScalarValues.current = Object.fromEntries(names.map((name) => [name, String(new FormData(form).get(name) ?? "")]));
  }} className="space-y-8">
    {initial.jobId && <input type="hidden" name="jobId" value={initial.jobId} />}
    {initial.versionId && <input type="hidden" name="versionId" value={initial.versionId} />}
    {initial.mode === "create" && <label className="block text-sm font-medium text-foreground">Default recruiter<select name="defaultRecruiterId" defaultValue={initial.defaultRecruiterId ?? ""} className="mt-2 flex h-10 w-full rounded-md border border-border bg-surface px-3 py-2 text-sm text-foreground sm:max-w-md"><option value="">Unassigned</option>{initial.recruiters.map((recruiter) => <option key={recruiter.id} value={recruiter.id}>{recruiter.full_name} — {recruiter.email}</option>)}</select><span className="mt-1 block text-xs text-muted-foreground">This job default is separate from application assignment.</span></label>}

    <section className="rounded-lg border border-border bg-surface p-6 shadow-card"><h2 className="text-lg font-semibold text-brand-navy">Job details</h2><div className="mt-5 grid gap-4 sm:grid-cols-2"><label className="text-sm font-medium text-foreground sm:col-span-2">Title<Input name="title" required defaultValue={initial.version.title} className="mt-2" /></label><label className="text-sm font-medium text-foreground">Department<Input name="department" defaultValue={initial.version.department ?? ""} className="mt-2" /></label><label className="text-sm font-medium text-foreground">Location<Input name="location" defaultValue={initial.version.location ?? ""} className="mt-2" /></label><label className="text-sm font-medium text-foreground">Employment type<Input name="employmentType" defaultValue={initial.version.employment_type ?? ""} className="mt-2" /></label><label className="text-sm font-medium text-foreground sm:col-span-2">Description<Textarea name="description" required defaultValue={initial.version.description} className="mt-2" /></label><label className="text-sm font-medium text-foreground sm:col-span-2">Responsibilities<Textarea name="responsibilities" defaultValue={initial.version.responsibilities ?? ""} className="mt-2" /></label><label className="text-sm font-medium text-foreground sm:col-span-2">Requirements<Textarea name="requirements" required defaultValue={initial.version.requirements} className="mt-2" /></label><label className="text-sm font-medium text-foreground sm:col-span-2">Assessment instructions<Textarea name="assessmentInstructions" defaultValue={initial.version.assessment_instructions ?? ""} className="mt-2" /></label></div></section>

    <section className="rounded-lg border border-border bg-surface p-6 shadow-card"><h2 className="text-lg font-semibold text-brand-navy">Assessment thresholds</h2><div className="mt-5 grid gap-4 sm:grid-cols-3"><label className="text-sm font-medium text-foreground">Shortlist minimum<Input name="thresholdShortlistMin" type="number" min="0" max="100" step="0.01" required defaultValue={initial.version.threshold_shortlist_min} className="mt-2" /></label><label className="text-sm font-medium text-foreground">Maybe minimum<Input name="thresholdMaybeMin" type="number" min="0" max="100" step="0.01" required defaultValue={initial.version.threshold_maybe_min} className="mt-2" /></label><label className="text-sm font-medium text-foreground">Evidence coverage<Input name="minEvidenceCoveragePercent" type="number" min="0" max="100" step="0.01" defaultValue={initial.version.min_evidence_coverage_percent ?? ""} className="mt-2" /></label></div><label className="mt-4 block text-sm font-medium text-foreground">Change summary<Input name="changeSummary" defaultValue={initial.version.change_summary ?? ""} className="mt-2" /></label></section>

    <section className="rounded-lg border border-border bg-surface p-6 shadow-card"><div className="flex items-start justify-between gap-4"><div><h2 className="text-lg font-semibold text-brand-navy">Assessment criteria</h2><p className="mt-1 text-sm text-muted-foreground">Criteria keys must be unique and weights cannot be negative.</p></div><Button type="button" variant="secondary" size="sm" onClick={() => setCriteria((items) => [...items, { id: `criterion-${Date.now()}`, criterion_key: "", label: "", description: "", weight: "0", sort_order: String(items.length), is_required: false }])}>Add criterion</Button></div><input type="hidden" name="criteria" value={JSON.stringify(criteria)} readOnly /><div className="mt-5 space-y-4">{criteria.map((criterion) => <div key={criterion.id} className="rounded-md border border-border p-4"><div className="grid gap-3 sm:grid-cols-2"><label className="text-sm font-medium">Key<Input value={criterion.criterion_key} onChange={(event) => updateCriterion(criterion.id, "criterion_key", event.target.value)} className="mt-1" /></label><label className="text-sm font-medium">Label<Input value={criterion.label} onChange={(event) => updateCriterion(criterion.id, "label", event.target.value)} className="mt-1" /></label><label className="text-sm font-medium sm:col-span-2">Description<Textarea value={criterion.description} onChange={(event) => updateCriterion(criterion.id, "description", event.target.value)} className="mt-1" /></label><label className="text-sm font-medium">Weight<Input type="number" min="0" step="0.001" value={criterion.weight} onChange={(event) => updateCriterion(criterion.id, "weight", event.target.value)} className="mt-1" /></label><label className="text-sm font-medium">Sort order<Input type="number" min="0" step="1" value={criterion.sort_order} onChange={(event) => updateCriterion(criterion.id, "sort_order", event.target.value)} className="mt-1" /></label></div><label className="mt-3 flex items-center gap-2 text-sm"><input type="checkbox" checked={criterion.is_required} onChange={(event) => updateCriterion(criterion.id, "is_required", event.target.checked)} />Required criterion</label><Button type="button" variant="ghost" size="sm" className="mt-3" onClick={() => setCriteria((items) => items.filter((item) => item.id !== criterion.id))}>Remove criterion</Button></div>)}{criteria.length === 0 && <p className="text-sm text-muted-foreground">No criteria added.</p>}</div></section>

    <section className="rounded-lg border border-border bg-surface p-6 shadow-card"><div className="flex items-start justify-between gap-4"><div><h2 className="text-lg font-semibold text-brand-navy">Screening questions</h2><p className="mt-1 text-sm text-muted-foreground">Dropdown options may be entered as a JSON array.</p></div><Button type="button" variant="secondary" size="sm" onClick={() => setQuestions((items) => [...items, { id: `question-${Date.now()}`, question_key: "", question_text: "", question_type: "short_text", options: "", is_required: false, sort_order: String(items.length) }])}>Add question</Button></div><input type="hidden" name="questions" value={JSON.stringify(questions)} readOnly /><div className="mt-5 space-y-4">{questions.map((question) => <div key={question.id} className="rounded-md border border-border p-4"><div className="grid gap-3 sm:grid-cols-2"><label className="text-sm font-medium">Key<Input value={question.question_key} onChange={(event) => updateQuestion(question.id, "question_key", event.target.value)} className="mt-1" /></label><label className="text-sm font-medium">Question<Input value={question.question_text} onChange={(event) => updateQuestion(question.id, "question_text", event.target.value)} className="mt-1" /></label><label className="text-sm font-medium">Type<select value={question.question_type} onChange={(event) => updateQuestion(question.id, "question_type", event.target.value)} className="mt-1 flex h-10 w-full rounded-md border border-border bg-surface px-3 py-2 text-sm"><option value="short_text">Short text</option><option value="long_text">Long text</option><option value="dropdown">Dropdown</option><option value="yes_no">Yes / No</option></select></label><label className="text-sm font-medium">Sort order<Input type="number" min="0" step="1" value={question.sort_order} onChange={(event) => updateQuestion(question.id, "sort_order", event.target.value)} className="mt-1" /></label><label className="text-sm font-medium sm:col-span-2">Options JSON<Input value={question.options} onChange={(event) => updateQuestion(question.id, "options", event.target.value)} placeholder='["Option A", "Option B"]' className="mt-1" /></label></div><label className="mt-3 flex items-center gap-2 text-sm"><input type="checkbox" checked={question.is_required} onChange={(event) => updateQuestion(question.id, "is_required", event.target.checked)} />Required question</label><Button type="button" variant="ghost" size="sm" className="mt-3" onClick={() => setQuestions((items) => items.filter((item) => item.id !== question.id))}>Remove question</Button></div>)}{questions.length === 0 && <p className="text-sm text-muted-foreground">No questions added.</p>}</div></section>

    {state.message && <p role="alert" className={state.ok ? "text-sm text-brand-navy" : "text-sm text-destructive"}>{state.message}</p>}<Button type="submit" disabled={pending}>{pending ? "Saving…" : initial.mode === "create" ? "Create draft job" : "Save draft"}</Button>
  </form>;
}
