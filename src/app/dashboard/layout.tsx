export const instant = false;

import { requireActiveProfile } from "@/lib/auth/server";

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  await requireActiveProfile();
  return children;
}
