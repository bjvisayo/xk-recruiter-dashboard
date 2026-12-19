export const instant = false;

import { requireActiveProfile } from "@/lib/auth/server";

import { AppShell } from "@/components/shell/app-shell";
import { Badge } from "@/components/ui/badge";
import { DashboardMetrics } from "@/components/dashboard/dashboard-metrics";
import { readDashboardMetrics } from "@/server/dashboard/queries";

export default async function DashboardPage() {
  const { profile } = await requireActiveProfile();
  const metrics = await readDashboardMetrics(profile);

  return (
    <AppShell profile={profile}>
      <section aria-labelledby="dashboard-heading" className="mx-auto max-w-5xl">
        <div className="mb-8 flex flex-col gap-4 border-b border-border pb-8 sm:flex-row sm:items-start sm:justify-between">
          <div className="max-w-2xl"><div className="mb-3 text-sm font-semibold text-brand-coral">Authenticated workspace</div><h1 id="dashboard-heading" className="text-3xl font-semibold tracking-tight text-brand-navy sm:text-4xl">Welcome to the recruiter dashboard.</h1><p className="mt-4 text-base leading-7 text-muted-foreground">Here is the current recruitment activity across your workspace.</p></div>
          <Badge variant="info" className="self-start">{profile.role === "admin" ? "Admin access" : "Recruiter access"}</Badge>
        </div>
        <DashboardMetrics metrics={metrics} />
      </section>
    </AppShell>
  );
}
