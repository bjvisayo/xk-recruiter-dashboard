import type { JobVersion } from "@/lib/jobs/types";
import { JobVersionDetails } from "./job-version-details";

export function JobDraftVersions({ versions }: { versions: JobVersion[] }) { if (versions.length === 0) return null; return <section aria-labelledby="draft-versions-heading" className="space-y-4"><div><h2 id="draft-versions-heading" className="text-lg font-semibold text-brand-navy">Unpublished draft versions</h2><p className="mt-1 text-sm text-muted-foreground">Visible to administrators only.</p></div>{versions.map((version) => <JobVersionDetails key={version.id} version={version} heading={`Draft version ${version.version_number}`} />)}</section>; }

