import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const component = await readFile(new URL("../src/components/applications/application-list.tsx", import.meta.url), "utf8");

test("applications use a single keyboard-accessible row navigation target", () => {
  assert.match(component, /useRouter/);
  assert.match(component, /role="link"/);
  assert.match(component, /tabIndex=\{0\}/);
  assert.match(component, /onKeyDown=\{\(event\) =>/);
  assert.match(component, /event\.key === "Enter"/);
  assert.match(component, /router\.push\(href\)/);
  assert.match(component, /focus-visible:outline-2/);
  assert.doesNotMatch(component, /\bView\b/);
  assert.doesNotMatch(component, /<Link\b/);
  assert.doesNotMatch(component, /<TableHead><span className="sr-only">Action/);
});

test("row navigation preserves the existing detail URL and return query", () => {
  assert.match(component, /returnQuery/);
  assert.match(component, /`\/dashboard\/applications\/\$\{applicationId\}\$\{returnQuery \? `\?\$\{returnQuery\}` : ""\}`/);
  assert.match(component, /applicationHref\(application\.application_id\)/);
});

test("row clicks leave interactive descendants available for their own behavior", () => {
  assert.match(component, /isInteractiveTarget/);
  assert.match(component, /closest\("a,button,input,select,textarea,\[role='button'\],\[role='link'\]"\)/);
  assert.match(component, /interactiveTarget !== null && interactiveTarget !== currentTarget/);
});

test("application table uses constrained columns without sacrificing assessment width", () => {
  assert.match(component, /className="table-fixed \[&_th\]:px-1 \[&_td\]:px-1"/);
  assert.match(component, /<colgroup><col className="w-\[7rem\]" \/><col className="w-\[6rem\]" \/>/);
  assert.match(component, /<col className="w-\[22rem\]" \/><\/colgroup>/);
  assert.match(component, /className="min-w-\[22rem\] px-0">Assessment/);
  assert.match(component, /className="whitespace-nowrap">Submitted/);
});
