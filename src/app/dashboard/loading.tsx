function MetricCardSkeleton() {
  return <div className="h-32 animate-pulse rounded-lg border border-border bg-surface shadow-card" aria-hidden="true" />;
}

export default function Loading() {
  return (
    <section aria-label="Loading dashboard overview" className="mx-auto max-w-5xl">
      <div className="mb-8 border-b border-border pb-8">
        <div className="h-4 w-40 animate-pulse rounded bg-surface-muted" />
        <div className="mt-4 h-10 max-w-xl animate-pulse rounded bg-surface-muted" />
        <div className="mt-4 h-5 max-w-2xl animate-pulse rounded bg-surface-muted" />
      </div>
      <div className="mb-4 h-6 w-48 animate-pulse rounded bg-surface-muted" />
      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-5">
        {Array.from({ length: 5 }, (_, index) => <MetricCardSkeleton key={index} />)}
      </div>
    </section>
  );
}

