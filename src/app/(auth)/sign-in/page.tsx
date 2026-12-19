import { redirect } from "next/navigation";

import { createSupabaseServerClient } from "@/lib/supabase/server";

import { SignInForm } from "./sign-in-form";

type SignInPageProps = { searchParams: Promise<{ error?: string }> };

export const instant = false;

export default async function SignInPage({ searchParams }: SignInPageProps) {
  const supabase = await createSupabaseServerClient();
  const { data } = await supabase.auth.getUser();
  const params = await searchParams;
  if (data.user && !params.error) redirect("/dashboard");

  return (
    <main className="flex min-h-screen items-center justify-center bg-background px-5 py-10">
      <section className="w-full max-w-md rounded-xl border border-border bg-surface p-7 shadow-card sm:p-9">
        <div className="mb-8">
          <div className="mb-5 flex items-center gap-3">
            <div className="flex size-10 items-center justify-center rounded-md bg-brand-coral text-sm font-bold text-white">XK</div>
            <div><p className="text-sm font-semibold tracking-tight text-brand-navy">XK Recruiter</p><p className="text-xs text-muted-foreground">Operations workspace</p></div>
          </div>
          <h1 className="text-2xl font-semibold tracking-tight text-brand-navy">Sign in</h1>
          <p className="mt-2 text-sm leading-6 text-muted-foreground">Use your invited agency account to continue.</p>
        </div>
        <SignInForm error={params.error === "not-authorized" ? "Your account is not authorized to access this workspace." : null} />
      </section>
    </main>
  );
}
