import type { JobVersion } from "@/lib/jobs/types";
import Link from "next/link";
import { JobVersionDetails } from "./job-version-details";

export function JobDraftVersions({ jobId, versions }: { jobId: string; versions: JobVersion[] }) { if (versions.length === 0) return null; return <section aria-labelledby="draft-versions-heading" className="space-y-4"><div><h2 id="draft-versions-heading" className="text-lg font-semibold text-brand-navy">Unpublished draft versions</h2><p className="mt-1 text-sm text-muted-foreground">Visible to administrators only.</p></div>{versions.map((version) => <div key={version.id} className="space-y-3"><JobVersionDetails version={version} heading={`Draft version ${version.version_number}`} /><Link href={`/dashboard/jobs/${jobId}/edit?versionId=${version.id}`} className="inline-flex rounded-md text-sm font-semibold text-brand-coral underline-offset-4 hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-coral focus-visible:ring-offset-2">Edit draft version</Link></div>)}</section>; }

