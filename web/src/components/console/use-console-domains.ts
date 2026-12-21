"use client";

import * as React from "react";

import { usePermissions } from "@/hooks/use-permissions";
import { filterSidebarByPermissions, sidebarItems } from "@/navigation/sidebar/sidebar-items";

import { buildConsoleDomains, type ConsoleDomain } from "./console-nav";

// 按 /rbac/me 权限过滤后的控制台域列表；权限加载中（permissions=null）返回全量，
// 避免首屏闪空。后端仍是最终权威。
export function useConsoleDomains(): ConsoleDomain[] {
  const { permissions } = usePermissions();
  return React.useMemo(
    () => buildConsoleDomains(filterSidebarByPermissions(sidebarItems, permissions)),
    [permissions],
  );
}
