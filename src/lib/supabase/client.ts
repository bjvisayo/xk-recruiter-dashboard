"use client";

import { createBrowserClient } from "@supabase/ssr";
import type { SupabaseClient } from "@supabase/supabase-js";

import { publicSupabaseEnv } from "./env";

let browserClient: SupabaseClient | undefined;

export function createSupabaseBrowserClient(): SupabaseClient {
  browserClient ??= createBrowserClient(
    publicSupabaseEnv.url,
    publicSupabaseEnv.anonKey,
  );

  return browserClient;
}
