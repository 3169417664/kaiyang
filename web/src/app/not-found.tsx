"use client";

import Link from "next/link";

import { Button } from "@/components/ui/button";
import { tfNow } from "@/lib/i18n/now";

export default function NotFound() {
  return (
    <div className="flex h-dvh flex-col items-center justify-center space-y-2 text-center">
      <h1 className="font-semibold text-2xl">{tfNow("shell.i062", "页面不存在")}</h1>
      <p className="text-muted-foreground">{tfNow("shell.i063", "你要找的页面不存在或已被移动。")}</p>
      <Link prefetch={false} replace href="/function/tasks">
        <Button variant="outline">{tfNow("shell.i064", "回到工作台")}</Button>
      </Link>
    </div>
  );
}
