import type { LucideIcon } from "lucide-react";
import {
  BarChart3,
  Bell,
  BriefcaseBusiness,
  CalendarDays,
  ClipboardList,
  LayoutDashboard,
  Settings2,
  UsersRound,
} from "lucide-react";

export type PreviewRole = "admin" | "recruiter";

export type NavigationItem = {
  id: string;
  label: string;
  icon: LucideIcon;
  href?: string;
  available: boolean;
  adminOnly?: boolean;
};

export const navigationItems: NavigationItem[] = [
  { id: "overview", label: "Overview", icon: LayoutDashboard, href: "/dashboard", available: true },
  { id: "jobs", label: "Jobs", icon: BriefcaseBusiness, href: "/dashboard/jobs", available: true },
  { id: "applications", label: "Applications", icon: ClipboardList, href: "/dashboard/applications", available: true },
  { id: "candidates", label: "Candidates / Talent Pool", icon: UsersRound, available: false },
  { id: "interviews", label: "Interviews", icon: CalendarDays, available: false },
  { id: "reports", label: "Reports", icon: BarChart3, available: false },
  { id: "notifications", label: "Notifications", icon: Bell, available: false },
  { id: "settings", label: "Settings", icon: Settings2, available: false, adminOnly: true },
];

export function getVisibleNavigation(role: PreviewRole) {
  return navigationItems.filter((item) => !item.adminOnly || role === "admin");
}
