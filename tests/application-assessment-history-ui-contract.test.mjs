import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const component = await readFile(new URL("../src/components/applications/application-assessment-history.tsx", import.meta.url), "utf8");
const page = await readFile(new URL("../src/app/dashboard/applications/[applicationId]/page.tsx", import.meta.url), "utf8");
const action = await readFile(new URL("../src/server/applications/actions.ts", import.meta.url), "utf8");

test("detail page passes assessment history and preserves existing actions", () => {
  assert.match(page, /<ApplicationAssessmentHistory assessments=\{application\.assessment_history\}/);
  assert.match(page, /<ApplicationStatusAction applicationId=\{application\.application_id\}/);
  assert.match(page, /<ApplicationAssignmentAction applicationId=\{application\.application_id\}/);
  assert.match(page, /<ApplicationHistory statuses=\{application\.status_history\} assignments=\{application\.assignment_history\}/);
});

test("assessment history handles empty data, default selection, and selection changes", () => {
  assert.match(component, /assessments\[0\]\?\.id \?\? null/);
  assert.match(component, /assessments\.find\(\(assessment\) => assessment\.id === selectedAssessmentId\) \?\? assessments\[0\] \?\? null/);
  assert.match(component, /setSelectedAssessmentId\(assessment\.id\)/);
  assert.match(component, /No assessments are available for this application/);
  assert.match(component, /assessments\.map\(\(assessment\)/);
  assert.match(component, /aria-pressed=\{assessment\.id === selectedAssessment\?\.id\}/);
});

test("assessment entries and selected details expose only returned review fields", () => {
  for (const field of ["assessment_number", "status", "ai_recommendation", "calculated_overall_score", "requires_human_review", "provider_calculated_disagreement", "provider", "model_name", "created_at", "started_at", "completed_at"]) assert.match(component, new RegExp(`(?:assessment|selectedAssessment)\\.${field}`));
  for (const field of ["decision", "reason", "decided_by_full_name", "created_at"]) assert.match(component, new RegExp(`override\\.${field}`));
  assert.match(component, /Staff reviewer/);
  assert.doesNotMatch(component, /raw_output|criterion_results|disagreement_details|cv_text/);
});

test("override form uses the approved action, fields, statuses, decisions, and pending state", () => {
  assert.match(component, /useActionState\(createAssessmentOverride, initialState\)/);
  assert.match(component, /eligibleStatuses[\s\S]*completed[\s\S]*needs_manual_review/);
  assert.match(component, /name="assessmentId"/);
  assert.match(component, /name="decision"/);
  assert.match(component, /name="reason"/);
  assert.doesNotMatch(component, /name="(?:actorId|applicationId|status)"/);
  for (const decision of ["shortlist", "maybe", "review_for_rejection"]) assert.match(component, new RegExp(`decisions[\\s\\S]*${decision}`));
  assert.match(component, /required maxLength=\{1000\}/);
  assert.match(component, /disabled=\{pending\}/);
  assert.match(component, /state\.message/);
  assert.match(component, /handledSuccessRef = useRef\(false\)/);
  assert.match(component, /if \(pending\)[\s\S]*?handledSuccessRef\.current = false/);
  assert.match(component, /state\.ok && !handledSuccessRef\.current/);
  assert.match(component, /handledSuccessRef\.current = true/);
  assert.match(component, /router\.refresh\(\)/);
  assert.match(component, /formRef\.current\?\.reset\(\)/);
  assert.match(component, /ref=\{formRef\}/);
  assert.match(component, /selectedAssessmentId/);
  assert.match(action, /createAssessmentOverride/);
});

test("override form is hidden for ineligible assessments and preserves prior history", () => {
  assert.match(component, /eligibleStatuses\.includes\(selectedAssessment\.status\)/);
  assert.match(component, /Human overrides are available only for completed assessments/);
  assert.match(component, /overrides\.map\(\(override\)/);
  assert.match(component, /No human overrides recorded/);
});
