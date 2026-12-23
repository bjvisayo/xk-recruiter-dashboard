"use client";

import { useActionState, useEffect } from "react";
import { useRouter } from "next/navigation";

import { Button } from "@/components/ui/button";
import { createJobDraftVersion, type JobActionState } from "@/server/jobs/actions";

const initialState: JobActionState = { ok: false, message: null };

export function CreateDraftVersionButton({ jobId }: { jobId: string }) {
  const router = useRouter();
  const [state, formAction, pending] = useActionState(createJobDraftVersion, initialState);

  useEffect(() => {
    if (state.ok && state.jobId && state.versionId) router.push(`/dashboard/jobs/${state.jobId}/edit?versionId=${state.versionId}`);
  }, [router, state]);

  return <div><form action={formAction}><input type="hidden" name="jobId" value={jobId} /><Button type="submit" variant="secondary" disabled={pending}>{pending ? "Creating draft…" : "Create draft version"}</Button></form>{state.message && !state.ok && <p role="alert" className="mt-2 text-sm text-destructive">{state.message}</p>}</div>;
}
