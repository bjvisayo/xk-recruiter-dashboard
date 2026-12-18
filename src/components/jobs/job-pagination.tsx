import Link from "next/link";

function pageHref(page: number, search: string, status: string | null) { const params = new URLSearchParams(); if (search) params.set("search", search); if (status) params.set("status", status); if (page > 1) params.set("page", String(page)); const query = params.toString(); return query ? `/dashboard/jobs?${query}` : "/dashboard/jobs"; }

const linkClass = "inline-flex h-9 items-center justify-center rounded-md border border-border bg-surface px-3 text-sm font-semibold text-foreground transition-colors hover:bg-surface-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-coral focus-visible:ring-offset-2 focus-visible:ring-offset-background";

export function JobPagination({ page, search, status, hasNext }: { page: number; search: string; status: string | null; hasNext: boolean }) {
  if (page === 1 && !hasNext) return null;
  return <nav aria-label="Jobs pagination" className="mt-5 flex items-center justify-between">{page > 1 ? <Link className={linkClass} href={pageHref(page - 1, search, status)}>Previous</Link> : <span />}{<span className="text-sm text-muted-foreground">Page {page}</span>}{hasNext ? <Link className={linkClass} href={pageHref(page + 1, search, status)}>Next</Link> : <span />}</nav>;
}

