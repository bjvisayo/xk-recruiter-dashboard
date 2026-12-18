import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";

import { canonicalizeAndHash } from "../src/server/integration-sync/canonicalization.mjs";

test("orders object keys according to RFC 8785", () => {
  const result = canonicalizeAndHash({ z: 1, a: 2, middle: 3 });

  assert.equal(result.canonicalJcs, '{"a":2,"middle":3,"z":1}');
});

test("normalizes Unicode string values to NFC before canonicalization", () => {
  const decomposed = "e\u0301";
  const composed = "\u00e9";

  const decomposedResult = canonicalizeAndHash({ name: decomposed });
  const composedResult = canonicalizeAndHash({ name: composed });

  assert.equal(decomposedResult.canonicalJcs, '{"name":"é"}');
  assert.equal(decomposedResult.canonicalJcs, composedResult.canonicalJcs);
  assert.equal(decomposedResult.sha256, composedResult.sha256);
});

test("normalizes object keys and rejects normalized-key collisions", () => {
  const decomposed = canonicalizeAndHash({ ["e\u0301"]: "value" });
  const composed = canonicalizeAndHash({ ["é"]: "value" });

  assert.equal(decomposed.canonicalJcs, '{"é":"value"}');
  assert.equal(decomposed.canonicalJcs, composed.canonicalJcs);
  assert.throws(
    () => canonicalizeAndHash({ ["e\u0301"]: 1, ["é"]: 2 }),
    /collide after NFC normalization/,
  );
});

test("rejects sparse arrays and preserves explicit nulls in dense arrays", () => {
  const missingFirst = [];
  missingFirst.length = 1;
  assert.throws(() => canonicalizeAndHash(missingFirst), /dense array.*missing index 0/);

  const missingMiddle = ["first", "middle", "last"];
  delete missingMiddle[1];
  assert.throws(() => canonicalizeAndHash(missingMiddle), /dense array.*missing index 1/);

  assert.equal(
    canonicalizeAndHash(["first", null, "last"]).canonicalJcs,
    '["first",null,"last"]',
  );
});

test("rejects values outside the JSON-compatible domain", () => {
  for (const value of [undefined, () => {}, 1n, NaN, Infinity, -Infinity]) {
    assert.throws(() => canonicalizeAndHash({ value }), /unsupported|finite number/);
  }
  assert.throws(() => canonicalizeAndHash({ value: "\uD800" }), /unpaired surrogate/);

  const cyclic = {};
  cyclic.self = cyclic;
  assert.throws(() => canonicalizeAndHash(cyclic), /cyclic/);
  assert.throws(() => canonicalizeAndHash(new Date()), /plain JSON objects/);
});

test("canonicalizes nested objects and arrays recursively", () => {
  const result = canonicalizeAndHash({
    rows: [{ z: "last", a: "first" }, { nested: { b: 2, a: 1 } }],
  });

  assert.equal(
    result.canonicalJcs,
    '{"rows":[{"a":"first","z":"last"},{"nested":{"a":1,"b":2}}]}',
  );
});

test("uses RFC 8785 number serialization rather than display formatting", () => {
  const result = canonicalizeAndHash({ integer: 1.0, negativeZero: -0, decimal: 1.5 });

  assert.equal(result.canonicalJcs, '{"decimal":1.5,"integer":1,"negativeZero":0}');
});

test("returns bytes and a deterministic SHA-256 hash for the exact JCS text", () => {
  const first = canonicalizeAndHash({ score: "82.00", application_id: "app-1" });
  const second = canonicalizeAndHash({ application_id: "app-1", score: "82.00" });
  const expectedHash = createHash("sha256").update(first.utf8Bytes).digest("hex");

  assert.deepEqual(first.utf8Bytes, new TextEncoder().encode(first.canonicalJcs));
  assert.equal(first.sha256, expectedHash);
  assert.equal(first.canonicalJcs, second.canonicalJcs);
  assert.equal(first.sha256, second.sha256);
});

