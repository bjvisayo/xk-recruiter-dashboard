import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const metrics = await readFile(new URL("../src/components/dashboard/dashboard-metrics.tsx", import.meta.url), "utf8");
const card = await readFile(new URL("../src/components/dashboard/metric-card.tsx", import.meta.url), "utf8");

test("dashboard metrics use the existing applications route and status filters", () => {
  assert.match(metrics, /label="Total applications"[^\n]+href="\/dashboard\/applications"/);
  assert.match(metrics, /label="Awaiting screening"[^\n]+href="\/dashboard\/applications\?status=new"/);
  assert.match(metrics, /label="Shortlisted applications"[^\n]+href="\/dashboard\/applications\?status=shortlisted"/);
  assert.doesNotMatch(metrics, /status=awaiting_screening|status=completed|status=awaiting_human_review/);
});

test("assessment metric cards remain on the authorized applications route when no assessment filter exists", () => {
  assert.match(metrics, /label="Completed AI assessments"[^\n]+href="\/dashboard\/applications"/);
  assert.match(metrics, /label="Awaiting human review"[^\n]+href="\/dashboard\/applications"/);
});

test("metric cards are full-card keyboard-accessible links with feedback states", () => {
  assert.match(card, /import Link from "next\/link"/);
  assert.match(card, /href=\{href\}/);
  assert.match(card, /aria-label=\{`View \$\{label\.toLowerCase\(\)\}`\}/);
  assert.match(card, /group-hover:border-brand-coral\/50/);
  assert.match(card, /focus-visible:ring-2/);
  assert.match(card, /group-active:bg-surface-muted/);
});
