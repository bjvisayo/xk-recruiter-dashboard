"use client";

import { Button } from "@/components/ui/button";

export default function Error({ reset }: { error: Error & { digest?: string }; reset: () => void }) {
  return (
    <section role="alert" aria-labelledby="dashboard-error-heading" className="mx-auto max-w-5xl rounded-lg border border-destructive/20 bg-destructive-surface p-6">
      <h1 id="dashboard-error-heading" className="text-lg font-semibold text-destructive">We could not load the dashboard overview.</h1>
      <p className="mt-2 text-sm leading-6 text-destructive/80">Please try again. If the problem continues, contact your administrator.</p>
      <Button variant="secondary" className="mt-5" onClick={() => reset()}>Try again</Button>
    </section>
  );
}

