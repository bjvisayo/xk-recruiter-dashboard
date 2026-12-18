import "server-only";

import { createClient, type SupabaseClient } from "@supabase/supabase-js";

import { publicSupabaseEnv } from "./env";

/** Server-only client for narrowly scoped privileged RPC calls. */
export function createSupabasePrivilegedServerClient(): SupabaseClient {
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

  if (!serviceRoleKey?.trim()) {
    throw new Error("Missing SUPABASE_SERVICE_ROLE_KEY environment variable.");
  }

  return createClient(publicSupabaseEnv.url, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
}

