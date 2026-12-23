import { AlertCircle, Bot, ClipboardList, Clock3, UserCheck } from "lucide-react";

import type { DashboardMetrics as DashboardMetricsData } from "@/lib/dashboard/types";
import { MetricCard } from "./metric-card";

type DashboardMetricsProps = {
  metrics: DashboardMetricsData;
};

export function DashboardMetrics({ metrics }: DashboardMetricsProps) {
  return (
    <section aria-labelledby="dashboard-metrics-heading" className="mt-8">
      <div className="mb-4">
        <h2 id="dashboard-metrics-heading" className="text-lg font-semibold text-brand-navy">Recruitment overview</h2>
        <p className="mt-1 text-sm text-muted-foreground">A current view of applications and assessment activity.</p>
      </div>
      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-5">
        <MetricCard label="Total applications" value={metrics.total_applications} icon={ClipboardList} href="/dashboard/applications" />
        <MetricCard label="Awaiting screening" value={metrics.applications_awaiting_screening} icon={Clock3} href="/dashboard/applications?status=new" />
        <MetricCard label="Completed AI assessments" value={metrics.completed_ai_assessments} icon={Bot} href="/dashboard/applications" />
        <MetricCard label="Shortlisted applications" value={metrics.shortlisted_applications} icon={UserCheck} href="/dashboard/applications?status=shortlisted" />
        <MetricCard label="Awaiting human review" value={metrics.applications_awaiting_human_review} icon={AlertCircle} href="/dashboard/applications" />
      </div>
    </section>
  );
}

