import "server-only";

import canonicalize from "canonicalize";
import { createHash } from "node:crypto";

/**
 * Server-only integration-sync canonicalization boundary.
 *
 * `canonicalize` is the RFC 8785 implementation. This module only prepares
 * authoritative string values with NFC and returns the exact JCS text, UTF-8
 * bytes, and SHA-256 digest together so callers cannot hash a reconstruction.
 */
function assertJsonString(value, label) {
  // JSON strings cannot contain unpaired UTF-16 surrogates. Rejecting them
  // before JCS keeps the input in the RFC 8785/I-JSON domain.
  for (let index = 0; index < value.length; index += 1) {
    const code = value.charCodeAt(index);
    if (code >= 0xd800 && code <= 0xdbff) {
      const next = value.charCodeAt(index + 1);
      if (Number.isNaN(next) || next < 0xdc00 || next > 0xdfff) {
        throw new TypeError(`${label} contains an unpaired surrogate`);
      }
      index += 1;
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      throw new TypeError(`${label} contains an unpaired surrogate`);
    }
  }
}

function normalizeJsonValue(value, path, ancestors) {
  if (typeof value === "string") {
    assertJsonString(value, path);
    return value.normalize("NFC");
  }

  if (value === null || typeof value === "boolean") {
    return value;
  }

  if (typeof value === "number") {
    if (!Number.isFinite(value)) {
      throw new TypeError(`${path} must be a finite number`);
    }
    return value;
  }

  if (typeof value === "undefined" || typeof value === "function" || typeof value === "bigint" || typeof value === "symbol") {
    throw new TypeError(`${path} contains an unsupported JSON value`);
  }

  if (Array.isArray(value)) {
    if (ancestors.has(value)) {
      throw new TypeError(`${path} must not be cyclic`);
    }
    ancestors.add(value);
    const normalized = new Array(value.length);
    for (let index = 0; index < value.length; index += 1) {
      if (!Object.prototype.hasOwnProperty.call(value, index)) {
        throw new TypeError(`${path} must be a dense array; missing index ${index}`);
      }
      normalized[index] = normalizeJsonValue(value[index], `${path}[${index}]`, ancestors);
    }
    ancestors.delete(value);
    return normalized;
  }

  if (typeof value === "object") {
    const prototype = Object.getPrototypeOf(value);
    if (prototype !== Object.prototype && prototype !== null) {
      throw new TypeError(`${path} must contain only plain JSON objects`);
    }
    if (ancestors.has(value)) {
      throw new TypeError(`${path} must not be cyclic`);
    }

    const symbolKeys = Object.getOwnPropertySymbols(value);
    if (symbolKeys.length > 0) {
      throw new TypeError(`${path} contains unsupported symbol keys`);
    }

    ancestors.add(value);
    const normalized = {};
    for (const key of Object.keys(value)) {
      assertJsonString(key, `${path} key`);
      const normalizedKey = key.normalize("NFC");
      if (Object.prototype.hasOwnProperty.call(normalized, normalizedKey)) {
        throw new TypeError(`${path} contains keys that collide after NFC normalization`);
      }
      Object.defineProperty(normalized, normalizedKey, {
        value: normalizeJsonValue(value[key], `${path}.${normalizedKey}`, ancestors),
        enumerable: true,
        configurable: true,
        writable: true,
      });
    }
    ancestors.delete(value);
    return normalized;
  }

  throw new TypeError(`${path} contains an unsupported JSON value`);
}

/**
 * Canonicalize one approved payload or destination snapshot.
 *
 * The returned `canonicalJcs` is the exact string to pass as the SQL RPC's
 * JCS argument. `utf8Bytes` are the exact bytes hashed for that argument.
 */
export function canonicalizeAndHash(value) {
  const normalized = normalizeJsonValue(value, "$", new WeakSet());
  const canonicalJcs = canonicalize(normalized);

  if (typeof canonicalJcs !== "string") {
    throw new TypeError("Integration snapshot must have a JSON representation");
  }

  const utf8Bytes = new TextEncoder().encode(canonicalJcs);
  const sha256 = createHash("sha256").update(utf8Bytes).digest("hex");

  return Object.freeze({
    value: normalized,
    canonicalJcs,
    utf8Bytes,
    sha256,
  });
}

