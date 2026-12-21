"use client";

// LocaleGate：持有 locale 状态并把 LocaleProvider 挂进根布局。
// 值来源 = pojun_locale cookie（useLocaleState）；服务端事实源（settings 表
// ui_locale）由设置页保存后写回 cookie，这里只认 cookie，避免静态导出下的
// 请求瀑布。首帧渲染 LOCALE_DEFAULT，挂载后按 cookie 重渲染（与主题管道
// 同构的 post-hydration 更新，不产生 hydration mismatch）。

import * as React from "react";

import { LocaleProvider } from "./i18n-provider";
import { useLocaleState } from "./locale-state";

export function LocaleGate({ children }: { children: React.ReactNode }) {
  const { locale } = useLocaleState();
  // 静态导出的 HTML 是构建期默认语言（zh-CN）的产物，而客户端首帧按 cookie
  // 可能直接渲染其他语言，导致 hydration 文案不一致（React #418）。这里在
  // hydration 前先渲染同样式的占位（与服务端产物一致），挂载后再按实际
  // locale 渲染整棵子树（key=locale 确保只读 cookie 的 tfNow 文案同步刷新）。
  const [mounted, setMounted] = React.useState(false);
  React.useEffect(() => {
    setMounted(true);
  }, []);
  if (!mounted) {
    return (
      <LocaleProvider locale={locale}>
        <div className="flex min-h-svh items-center justify-center text-muted-foreground text-sm">
          <div aria-hidden className="size-4 animate-spin rounded-full border-2 border-current border-t-transparent" />
        </div>
      </LocaleProvider>
    );
  }
  return (
    <LocaleProvider locale={locale}>
      <React.Fragment key={locale}>{children}</React.Fragment>
    </LocaleProvider>
  );
}
