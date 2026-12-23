import type { LucideIcon } from "lucide-react";
import Link from "next/link";

type MetricCardProps = {
  label: string;
  value: number;
  icon: LucideIcon;
  href: string;
};

export function MetricCard({ label, value, icon: Icon, href }: MetricCardProps) {
  return (
    <Link
      href={href}
      aria-label={`View ${label.toLowerCase()}`}
      className="group block rounded-lg focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-coral focus-visible:ring-offset-2 focus-visible:ring-offset-background"
    >
      <article className="rounded-lg border border-border bg-surface p-5 shadow-card transition-colors group-hover:border-brand-coral/50 group-hover:bg-surface-muted/40 group-active:bg-surface-muted group-focus-visible:ring-2 group-focus-visible:ring-brand-coral">
      <div className="flex items-start justify-between gap-4">
        <p className="text-sm font-medium text-muted-foreground">{label}</p>
        <span className="flex size-9 items-center justify-center rounded-md bg-surface-muted text-brand-coral" aria-hidden="true">
          <Icon className="size-4" />
        </span>
      </div>
      <p className="mt-5 text-3xl font-semibold tracking-tight text-brand-navy">{value.toLocaleString()}</p>
      </article>
    </Link>
  );
}

