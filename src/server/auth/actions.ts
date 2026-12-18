"use server";

import { redirect } from "next/navigation";

import { createSupabaseServerClient } from "@/lib/supabase/server";

export type SignInState = { error: string | null };
export type SignOutState = { error: string | null };

export async function signIn(
  _previousState: SignInState,
  formData: FormData,
): Promise<SignInState> {
  const email = String(formData.get("email") ?? "").trim();
  const password = String(formData.get("password") ?? "");
  if (!email || !password) return { error: "Enter your email and password." };

  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) return { error: "Those sign-in details were not accepted." };
  redirect("/dashboard");
}

export async function signOut(_previousState: SignOutState): Promise<SignOutState> {
  void _previousState;
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.auth.signOut();
  if (error) return { error: "We could not sign you out. Please try again." };
  redirect("/sign-in");
}
