"use client";

import { useActionState, useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { ChevronDown, Menu, X } from "lucide-react";

import type { Profile } from "@/lib/auth/server";
import { signOut, type SignOutState } from "@/server/auth/actions";
import { cn } from "@/lib/utils";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Dialog, DialogClose, DialogContent, DialogDescription, DialogTitle, DialogTrigger } from "@/components/ui/dialog";
import { getVisibleNavigation, type NavigationItem } from "./navigation-config";

type AppShellProps = { children: React.ReactNode; profile: Profile };

function NavigationList({ items, activeId, onNavigate }: { items: NavigationItem[]; activeId: string; onNavigate: (item: NavigationItem) => void }) {
  return <nav aria-label="Primary navigation" className="space-y-1">{items.map((item) => { const Icon = item.icon; const isActive = item.id === activeId; const className = cn("group flex min-h-10 w-full items-center gap-3 rounded-md px-3 text-left text-sm font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-coral focus-visible:ring-offset-2 focus-visible:ring-offset-brand-navy-secondary", isActive ? "bg-brand-coral text-white" : "text-slate-300 hover:bg-white/10 hover:text-white", !item.available && "cursor-not-allowed opacity-55 hover:bg-transparent hover:text-slate-300"); const contents = <><Icon className="size-4 shrink-0" aria-hidden="true" /><span className="min-w-0 flex-1 truncate">{item.label}</span>{!item.available && <span className="text-[10px] font-semibold uppercase tracking-wide text-slate-400">Soon</span>}</>; return item.available && item.href ? <Link key={item.id} href={item.href} aria-current={isActive ? "page" : undefined} onClick={() => onNavigate(item)} className={className}>{contents}</Link> : <button key={item.id} type="button" disabled={!item.available} aria-current={isActive ? "page" : undefined} aria-disabled={!item.available} onClick={() => onNavigate(item)} className={className}>{contents}</button>; })}</nav>;
}

function isNavigationItemActive(item: NavigationItem, pathname: string) {
  if (!item.href) return false;
  return pathname === item.href || (item.href !== "/dashboard" && pathname.startsWith(`${item.href}/`));
}

function Sidebar({ profile, activeId, onNavigate }: { profile: Profile; activeId: string; onNavigate: (item: NavigationItem) => void }) {
  return <aside className="hidden min-h-screen w-64 shrink-0 flex-col bg-brand-navy-secondary text-white lg:fixed lg:inset-y-0 lg:flex"><div className="border-b border-white/10 px-6 py-6"><div className="flex items-center gap-3"><div className="flex size-9 items-center justify-center rounded-md bg-brand-coral text-sm font-bold text-white">XK</div><div><p className="text-sm font-semibold tracking-tight">XK Recruiter</p><p className="text-xs text-slate-400">Operations workspace</p></div></div></div><div className="flex-1 px-4 py-6"><p className="mb-3 px-3 text-[10px] font-semibold uppercase tracking-[0.18em] text-slate-500">Workspace</p><NavigationList items={getVisibleNavigation(profile.role)} activeId={activeId} onNavigate={onNavigate} /></div><div className="border-t border-white/10 px-6 py-5"><Badge className="border-white/15 bg-white/10 text-slate-300">Authenticated</Badge><p className="mt-2 text-xs leading-5 text-slate-400">Access is controlled by the server.</p></div></aside>;
}

function UserMenu({ profile }: { profile: Profile }) {
  const [signOutState, signOutAction, signOutPending] = useActionState<SignOutState, FormData>(signOut, { error: null });
  const initials = profile.full_name.split(/\s+/).map((part) => part[0]).join("").slice(0, 2).toUpperCase() || "XK";
  return <details className="relative"><summary className="flex cursor-pointer list-none items-center gap-3 rounded-md p-1.5 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-coral focus-visible:ring-offset-2 [&::-webkit-details-marker]:hidden"><span className="flex size-9 items-center justify-center rounded-full bg-brand-navy text-xs font-bold text-white" aria-hidden="true">{initials}</span><span className="hidden text-left sm:block"><span className="block text-sm font-semibold text-brand-navy">{profile.full_name}</span><span className="block text-xs text-muted-foreground">{profile.role === "admin" ? "Admin" : "Recruiter"}</span></span><ChevronDown className="size-4 text-muted-foreground" aria-hidden="true" /></summary><div className="absolute right-0 top-full z-20 mt-2 w-56 rounded-lg border border-border bg-surface p-2 shadow-dialog"><p className="px-3 py-2 text-xs leading-5 text-muted-foreground">{profile.email}</p>{signOutState.error && <p role="alert" className="px-3 py-2 text-xs leading-5 text-red-700">{signOutState.error}</p>}<button type="button" disabled className="w-full rounded-md px-3 py-2 text-left text-sm text-muted-foreground opacity-60">Profile · Coming soon</button><form action={signOutAction}><button type="submit" disabled={signOutPending} className="w-full rounded-md px-3 py-2 text-left text-sm text-foreground hover:bg-surface-muted disabled:cursor-wait disabled:opacity-60">{signOutPending ? "Signing out…" : "Sign out"}</button></form></div></details>;
}

export function AppShell({ children, profile }: AppShellProps) {
  const pathname = usePathname();
  const [mobileOpen, setMobileOpen] = useState(false);
  const visibleNavigation = getVisibleNavigation(profile.role);
  const activeId = visibleNavigation.find((item) => isNavigationItemActive(item, pathname))?.id ?? "overview";
  function handleNavigate(item: NavigationItem) { if (!item.available) return; setMobileOpen(false); }

  return <div className="min-h-screen bg-background text-foreground"><Sidebar profile={profile} activeId={activeId} onNavigate={handleNavigate} /><div className="min-h-screen lg:pl-64"><header className="sticky top-0 z-10 border-b border-border bg-background/95 backdrop-blur"><div className="flex min-h-16 items-center justify-between gap-4 px-5 sm:px-8 lg:px-10"><div className="flex min-w-0 items-center gap-3"><Dialog open={mobileOpen} onOpenChange={setMobileOpen}><DialogTrigger asChild><Button variant="secondary" size="icon" className="lg:hidden" aria-label="Open navigation menu"><Menu className="size-4" aria-hidden="true" /></Button></DialogTrigger><DialogContent className="left-0 top-0 h-dvh w-[min(19rem,85vw)] max-w-none translate-x-0 translate-y-0 rounded-none border-y-0 border-l-0 border-r border-border bg-brand-navy-secondary p-0 text-white shadow-dialog"><DialogTitle className="sr-only">Mobile navigation</DialogTitle><DialogDescription className="sr-only">Authenticated navigation for the XK Recruiter Dashboard.</DialogDescription><div className="flex h-full flex-col"><div className="flex items-center justify-between border-b border-white/10 px-6 py-6"><p className="text-sm font-semibold">XK Recruiter</p><DialogClose asChild><Button variant="ghost" size="icon" className="text-slate-300 hover:bg-white/10 hover:text-white" aria-label="Close navigation menu"><X className="size-4" aria-hidden="true" /></Button></DialogClose></div><div className="flex-1 overflow-y-auto px-4 py-6"><NavigationList items={visibleNavigation} activeId={activeId} onNavigate={handleNavigate} /></div></div></DialogContent></Dialog><div className="min-w-0"><p className="truncate text-sm font-semibold text-brand-navy">Agency workspace</p><p className="truncate text-xs text-muted-foreground">{activeId === "overview" ? "Overview" : "Shell preview"}</p></div></div><UserMenu profile={profile} /></div></header><main className="px-5 py-8 sm:px-8 lg:px-10">{children}</main></div></div>;
}
