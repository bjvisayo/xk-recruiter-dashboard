"use client";

import { useActionState, useEffect, useState } from "react";
import { useRouter } from "next/navigation";

import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { assignApplication, type ApplicationAssignmentActionState } from "@/server/applications/assignment";
import type { ActiveRecruiter } from "@/server/applications/recruiter-queries";

const initialState: ApplicationAssignmentActionState = { ok: false, message: null };

export function ApplicationAssignmentAction({ applicationId, assignedRecruiterId, recruiters }: { applicationId: string; assignedRecruiterId: string | null; recruiters: ActiveRecruiter[] }) {
  const router = useRouter();
  const [selectedRecruiterId, setSelectedRecruiterId] = useState(assignedRecruiterId ?? "");
  const submitAssignment = async (previousState: ApplicationAssignmentActionState, formData: FormData) => {
    const result = await assignApplication(previousState, formData);
    if (!result.ok) setSelectedRecruiterId(assignedRecruiterId ?? "");
    return result;
  };
  const [state, formAction, pending] = useActionState(submitAssignment, initialState);

  useEffect(() => {
    if (state.ok) router.refresh();
  }, [router, state.ok, state.message]);

  return <section className="mb-8 rounded-lg border border-border bg-surface p-6 shadow-card" aria-labelledby="assignment-action-heading">
    <h2 id="assignment-action-heading" className="text-lg font-semibold text-brand-navy">Assignment</h2>
    <p className="mt-1 text-sm text-muted-foreground">Choose an active recruiter or leave the application unassigned.</p>
    <form action={formAction} className="mt-5 space-y-4">
      <input type="hidden" name="applicationId" value={applicationId} />
      <label className="block text-sm font-medium">Recruiter<select name="recruiterId" value={selectedRecruiterId} onChange={(event) => setSelectedRecruiterId(event.target.value)} disabled={pending} className="mt-2 flex h-10 w-full rounded-md border border-border bg-surface px-3 py-2 text-sm text-foreground sm:max-w-xl"><option value="">Unassigned</option>{recruiters.map((recruiter) => <option key={recruiter.id} value={recruiter.id}>{recruiter.full_name} ({recruiter.email})</option>)}</select></label>
      {recruiters.length === 0 && <p className="text-sm text-muted-foreground">There are no active recruiters available.</p>}
      <label className="block text-sm font-medium">Reason <span className="font-normal text-muted-foreground">(optional)</span><Textarea name="reason" maxLength={1000} disabled={pending} placeholder="Explain this assignment change" className="mt-2 sm:max-w-xl" /></label>
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center"><Button type="submit" disabled={pending}>{pending ? "Saving…" : "Save assignment"}</Button>{state.message && <p role={state.ok ? "status" : "alert"} className={state.ok ? "text-sm text-success" : "text-sm text-destructive"}>{state.message}</p>}</div>
    </form>
  </section>;
}
