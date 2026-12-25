"use client";

import { startTransition, useActionState, useEffect, useState } from "react";

import { Button } from "@/components/ui/button";
import { Dialog, DialogClose, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle, DialogTrigger } from "@/components/ui/dialog";
import { publishJobVersion, type JobActionState } from "@/server/jobs/actions";

const initialState: JobActionState = { ok: false, message: null };

export function PublishJobVersionButton({ jobId, jobTitle, versionId, versionNumber }: { jobId: string; jobTitle: string; versionId: string; versionNumber: number }) {
  const [state, formAction, pending] = useActionState(publishJobVersion, initialState);
  const [open, setOpen] = useState(false);

  useEffect(() => {
    if (state.ok) startTransition(() => setOpen(false));
  }, [state.ok]);

  return <div className="flex flex-wrap items-center gap-3">
    <Dialog open={open} onOpenChange={setOpen}>
      <DialogTrigger asChild><Button type="button">Publish version</Button></DialogTrigger>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Publish this job version?</DialogTitle>
          <DialogDescription>You are about to publish <span className="font-semibold text-foreground">{jobTitle}</span>, draft version {versionNumber}. Published versions are immutable and will become the job’s current version.</DialogDescription>
        </DialogHeader>
        <DialogFooter>
          <DialogClose asChild><Button type="button" variant="secondary">Cancel</Button></DialogClose>
          <form action={formAction}>
            <input type="hidden" name="jobId" value={jobId} />
            <input type="hidden" name="versionId" value={versionId} />
            <Button type="submit" disabled={pending}>{pending ? "Publishing…" : "Confirm publish"}</Button>
          </form>
        </DialogFooter>
      </DialogContent>
    </Dialog>
    {state.message && <p role={state.ok ? "status" : "alert"} className={state.ok ? "text-sm text-brand-navy" : "text-sm text-destructive"}>{state.message}</p>}
  </div>;
}
