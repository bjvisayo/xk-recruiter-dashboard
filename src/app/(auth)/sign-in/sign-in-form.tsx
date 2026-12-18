"use client";

import { useActionState } from "react";

import { signIn, type SignInState } from "@/server/auth/actions";

const initialState: SignInState = { error: null };

export function SignInForm({ error: initialError }: { error: string | null }) {
  const [state, formAction, pending] = useActionState(signIn, initialState);
  const error = state.error ?? initialError;

  return (
    <form action={formAction} className="space-y-5">
      {error && <p role="alert" className="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-sm text-red-700">{error}</p>}
      <label className="block text-sm font-medium text-foreground">Email<input name="email" type="email" autoComplete="email" required className="mt-2 h-11 w-full rounded-md border border-border bg-background px-3 text-sm outline-none focus-visible:ring-2 focus-visible:ring-brand-coral" /></label>
      <label className="block text-sm font-medium text-foreground">Password<input name="password" type="password" autoComplete="current-password" required className="mt-2 h-11 w-full rounded-md border border-border bg-background px-3 text-sm outline-none focus-visible:ring-2 focus-visible:ring-brand-coral" /></label>
      <button type="submit" disabled={pending} className="h-11 w-full rounded-md bg-brand-coral px-4 text-sm font-semibold text-white transition-opacity hover:opacity-90 disabled:cursor-wait disabled:opacity-60">{pending ? "Signing in…" : "Sign in"}</button>
    </form>
  );
}
