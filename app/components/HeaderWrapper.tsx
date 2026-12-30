"use client";

import { usePathname } from "next/navigation";
import AppHeader from "./AppHeader";

export default function HeaderWrapper() {
  const pathname = usePathname();

  const publicRoutes = ["/", "/login"];

  if (publicRoutes.includes(pathname) || pathname === "/supplier-portal" || pathname.startsWith("/supplier-portal/")) {
    return null;
  }

  return <AppHeader />;
}
