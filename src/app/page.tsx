"use client";

import { useState } from "react";
import { AlertTriangle, BriefcaseBusiness, CheckCircle2, Info } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle, DialogTrigger } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Textarea } from "@/components/ui/textarea";

const applications = [
  { name: "Amara Okafor", role: "Senior Project Manager", status: "Shortlisted", score: "92" },
  { name: "Jon Bell", role: "BIM Lead", status: "Screening", score: "74" },
  { name: "Maya Chen", role: "Design Coordinator", status: "New", score: "—" },
];

const statusVariant = { Shortlisted: "success", Screening: "warning", New: "info" } as const;

export default function Home() {
  const [dialogOpen, setDialogOpen] = useState(false);

  return (
    <main className="min-h-screen bg-background px-5 py-10 text-foreground sm:px-8 lg:px-12">
      <div className="mx-auto max-w-6xl space-y-10">
        <header className="flex flex-col gap-6 border-b border-border pb-8 sm:flex-row sm:items-end sm:justify-between">
          <div className="space-y-3">
            <div className="flex items-center gap-2 text-sm font-semibold text-brand-coral">
              <BriefcaseBusiness className="size-4" aria-hidden="true" />
              XK Recruiter Dashboard
            </div>
            <div>
              <p className="mb-2 text-xs font-semibold uppercase tracking-[0.18em] text-muted-foreground">UI foundation showcase</p>
              <h1 className="text-3xl font-semibold tracking-tight text-brand-navy sm:text-4xl">A calm, clear system for recruitment operations.</h1>
            </div>
            <p className="max-w-2xl text-base leading-7 text-muted-foreground">Temporary verification surface for XK design tokens and reusable components. The sample records below are illustrative only.</p>
          </div>
          <Dialog open={dialogOpen} onOpenChange={setDialogOpen}>
            <DialogTrigger asChild><Button className="shrink-0">Review component dialog</Button></DialogTrigger>
            <DialogContent>
              <DialogHeader>
                <DialogTitle>Component dialog</DialogTitle>
                <DialogDescription>This accessible dialog demonstrates focus management, keyboard dismissal, and a clear action hierarchy.</DialogDescription>
              </DialogHeader>
              <div className="rounded-md border border-info/20 bg-info-surface p-4 text-sm leading-6 text-info">Dialog content is intentionally illustrative and does not represent a real recruiter action.</div>
              <DialogFooter>
                <Button variant="secondary" onClick={() => setDialogOpen(false)}>Close</Button>
                <Button onClick={() => setDialogOpen(false)}>Acknowledge</Button>
              </DialogFooter>
            </DialogContent>
          </Dialog>
        </header>

        <section aria-labelledby="tokens-heading" className="space-y-4">
          <div><p className="text-xs font-semibold uppercase tracking-[0.18em] text-muted-foreground">01 / Tokens</p><h2 id="tokens-heading" className="mt-1 text-xl font-semibold text-brand-navy">Brand and semantic surfaces</h2></div>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            {[
              ["Primary coral", "#d56a48", "bg-brand-coral text-white"],
              ["Deep navy", "#091625", "bg-brand-navy text-white"],
              ["Secondary navy", "#0e1a2b", "bg-brand-navy-secondary text-white"],
              ["Neutral surface", "#ffffff", "bg-surface text-foreground"],
            ].map(([label, value, colorClass]) => <div key={label} className={`rounded-lg border border-border p-4 shadow-card ${colorClass}`}><div className="mb-8 text-sm font-semibold">{label}</div><div className="font-mono text-xs opacity-80">{value}</div></div>)}
          </div>
          <div className="flex flex-wrap gap-2" aria-label="Semantic status examples">
            <Badge variant="success"><CheckCircle2 className="mr-1.5 size-3.5" aria-hidden="true" />Success</Badge>
            <Badge variant="warning"><AlertTriangle className="mr-1.5 size-3.5" aria-hidden="true" />Needs attention</Badge>
            <Badge variant="destructive">Error</Badge>
            <Badge variant="info"><Info className="mr-1.5 size-3.5" aria-hidden="true" />Informational</Badge>
            <Badge>Neutral</Badge>
          </div>
        </section>

        <section aria-labelledby="type-heading" className="grid gap-8 rounded-lg border border-border bg-surface p-6 shadow-card lg:grid-cols-[1fr_1.2fr]">
          <div className="space-y-4">
            <div><p className="text-xs font-semibold uppercase tracking-[0.18em] text-muted-foreground">02 / Type</p><h2 id="type-heading" className="mt-1 text-xl font-semibold text-brand-navy">Readable hierarchy</h2></div>
            <div className="space-y-3"><p className="text-2xl font-semibold tracking-tight">Page title</p><p className="text-lg font-semibold">Section heading</p><p className="text-base leading-7">Body copy stays comfortable to read while remaining information-dense.</p><p className="text-sm text-muted-foreground">Secondary metadata and supporting context.</p><p className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">Label / metadata</p></div>
          </div>
          <form className="space-y-4" onSubmit={(event) => event.preventDefault()}>
            <div className="space-y-2"><label htmlFor="sample-search" className="text-sm font-semibold">Search candidates</label><Input id="sample-search" placeholder="Name or email" /><p className="text-xs text-muted-foreground">Inputs use a visible coral focus ring.</p></div>
            <div className="space-y-2"><label htmlFor="sample-note" className="text-sm font-semibold">Internal note preview</label><Textarea id="sample-note" placeholder="Write a clearly labelled illustrative note..." /></div>
            <div className="flex flex-wrap gap-2"><Button type="submit">Primary action</Button><Button variant="secondary">Secondary</Button><Button variant="ghost">Quiet action</Button><Button disabled>Disabled</Button></div>
          </form>
        </section>

        <section aria-labelledby="table-heading" className="space-y-4">
          <div><p className="text-xs font-semibold uppercase tracking-[0.18em] text-muted-foreground">03 / Table</p><h2 id="table-heading" className="mt-1 text-xl font-semibold text-brand-navy">Illustrative application records</h2></div>
          <div className="overflow-hidden rounded-lg border border-border bg-surface shadow-card">
            <Table><caption className="sr-only">Illustrative recruitment application records</caption><TableHeader><TableRow><TableHead>Candidate</TableHead><TableHead>Role</TableHead><TableHead>Status</TableHead><TableHead className="text-right">AI score</TableHead></TableRow></TableHeader><TableBody>{applications.map((application) => <TableRow key={application.name}><TableCell className="font-semibold">{application.name}</TableCell><TableCell className="text-muted-foreground">{application.role}</TableCell><TableCell><Badge variant={statusVariant[application.status as keyof typeof statusVariant]}>{application.status}</Badge></TableCell><TableCell className="text-right font-mono text-sm">{application.score}</TableCell></TableRow>)}</TableBody></Table>
          </div>
        </section>
      </div>
    </main>
  );
}
