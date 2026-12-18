import "server-only";

import type { User } from "@supabase/supabase-js";
import { redirect } from "next/navigation";

import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";
import { createSupabaseServerClient } from "@/lib/supabase/server";

export type ProfileRole = "admin" | "recruiter";

export type Profile = {
  id: string;
  full_name: string;
  email: string;
  role: ProfileRole;
  is_active: boolean;
};

export type AuthContext = { user: User; profile: Profile };

function isProfile(value: unknown): value is Profile {
  if (!value || typeof value !== "object") return false;
  const profile = value as Record<string, unknown>;
  return (
    typeof profile.id === "string" &&
    typeof profile.full_name === "string" &&
    typeof profile.email === "string" &&
    (profile.role === "admin" || profile.role === "recruiter") &&
    typeof profile.is_active === "boolean"
  );
}

export async function requireUser(): Promise<{ user: User }> {
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.auth.getUser();
  if (error || !data.user) redirect("/sign-in");
  return { user: data.user };
}

export async function requireActiveProfile(): Promise<AuthContext> {
  const { user } = await requireUser();
  const privilegedClient = createSupabasePrivilegedServerClient();
  const { data, error } = await privilegedClient.rpc("read_profile_for_auth_user", {
    p_auth_user_id: user.id,
  });
  const profileValue = Array.isArray(data) ? data[0] : data;

  if (error || !isProfile(profileValue) || !profileValue.is_active) {
    redirect("/sign-in?error=not-authorized");
  }

  return { user, profile: profileValue };
}

export async function requireRole(role: ProfileRole): Promise<AuthContext> {
  const context = await requireActiveProfile();
  if (context.profile.role !== role) redirect("/dashboard?error=forbidden");
  return context;
}

export async function requireAdmin(): Promise<AuthContext> {
  return requireRole("admin");
}

export async function requireRecruiter(): Promise<AuthContext> {
  return requireRole("recruiter");
}
