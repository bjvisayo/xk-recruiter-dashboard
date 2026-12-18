"use client";

import { useActionState, useEffect, useState } from "react";
import { useRouter } from "next/navigation";

import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { applicationStatuses, type ApplicationStatus } from "@/lib/applications/types";
import { changeApplicationStatus, type ApplicationStatusActionState } from "@/server/applications/actions";
import { ApplicationStatusBadge } from "./application-status-badge";

const initialState: ApplicationStatusActionState = { ok: false, message: null };
const requiredReasonStatuses: readonly ApplicationStatus[] = ["rejected", "withdrawn", "on_hold"];

export function ApplicationStatusAction({ applicationId, currentStatus }: { applicationId: string; currentStatus: ApplicationStatus }) {
  const router = useRouter();
  const [status, setStatus] = useState<ApplicationStatus>(currentStatus);
  const [state, formAction, pending] = useActionState(changeApplicationStatus, initialState);
  const requiresReason = requiredReasonStatuses.includes(status);

  useEffect(() => {
    if (state.ok) router.refresh();
  }, [router, state.ok, state.message]);

  return <section className="mb-8 rounded-lg border border-border bg-surface p-6 shadow-card" aria-labelledby="status-action-heading">
    <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
      <div><h2 id="status-action-heading" className="text-lg font-semibold text-brand-navy">Application status</h2><p className="mt-1 text-sm text-muted-foreground">Current status: <ApplicationStatusBadge status={currentStatus} /></p></div>
    </div>
    <form action={formAction} className="mt-5 space-y-4">
      <input type="hidden" name="applicationId" value={applicationId} />
      <label className="block text-sm font-medium">New status<select name="status" value={status} onChange={(event) => setStatus(event.target.value as ApplicationStatus)} disabled={pending} className="mt-2 flex h-10 w-full rounded-md border border-border bg-surface px-3 py-2 text-sm text-foreground sm:max-w-sm"><option value="">Select a status</option>{applicationStatuses.map((value) => <option key={value} value={value}>{value.replaceAll("_", " ")}</option>)}</select></label>
      {requiresReason && <label className="block text-sm font-medium">Change reason<span className="ml-1 text-destructive">*</span><Textarea name="changeReason" required maxLength={1000} disabled={pending} placeholder="Explain this status change" className="mt-2 sm:max-w-xl" /></label>}
      {status === "withdrawn" && <label className="block text-sm font-medium">Withdrawal reason<span className="ml-1 text-destructive">*</span><Textarea name="withdrawalReason" required maxLength={1000} disabled={pending} placeholder="Explain why the application was withdrawn" className="mt-2 sm:max-w-xl" /></label>}
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center"><Button type="submit" disabled={pending || !status}>{pending ? "Updating…" : "Update status"}</Button>{state.message && <p role={state.ok ? "status" : "alert"} className={state.ok ? "text-sm text-success" : "text-sm text-destructive"}>{state.message}</p>}</div>
    </form>
  </section>;
}
