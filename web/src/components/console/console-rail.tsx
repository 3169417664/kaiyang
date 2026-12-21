"use client";

import * as React from "react";

import Link from "next/link";
import { usePathname } from "next/navigation";

import { api } from "@/lib/api";
import { withBase } from "@/lib/base-path";
import { useT } from "@/lib/i18n/i18n-provider";

import { domainForPath } from "./console-nav";
import { useConsoleDomains } from "./use-console-domains";
import { useNavLabels } from "./use-nav-labels";

export function ConsoleRail() {
  const pathname = usePathname();
  const { domainLabel } = useNavLabels();
  const { t, tf } = useT();
  const domains = useConsoleDomains();
  const activeId = domainForPath(pathname, domains).domain.id;
  const [workers, setWorkers] = React.useState<number | null>(null);

  React.useEffect(() => {
    let alive = true;
    const tick = () => {
      void api
        .sidebarStatus()
        .then((r) => {
          if (alive) setWorkers(r.tasks_running);
        })
        .catch(() => undefined);
    };
    tick();
    const timer = window.setInterval(tick, 15000);
    return () => {
      alive = false;
      window.clearInterval(timer);
    };
  }, []);

  return (
    <aside className="c-rail" aria-label={tf("shell.railDomain", "作战域")}>
      <Link prefetch={false} href="/dashboard" className="c-brand" aria-label="KAIYANG 开阳">
        {/* 品牌标：开阳六边形星标 */}
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={withBase("/brand/kaiyang-mark.svg")} alt="" aria-hidden width={30} height={30} className="shrink-0" />
        {/* 品牌名角标：Logo 下方 */}
        <span className="c-brand-tag" title="KAIYANG">
          KAIYANG
        </span>
      </Link>

      <nav className="c-nav">
        {domains.map((domain) => {
          const Icon = domain.icon;
          const label = domainLabel(domain);
          return (
            <Link
              prefetch={false}
              key={domain.id}
              href={domain.home}
              className="c-nav-item"
              data-active={domain.id === activeId}
              title={label}
            >
              <Icon aria-hidden />
              <span>{label}</span>
            </Link>
          );
        })}
      </nav>

      <div className="c-rail-foot" title={tf("shell.runningWorkers", "运行中 Worker")}>
        <b className="tabular-nums">{workers ?? "—"}</b>
        <span>WORKERS</span>
      </div>
    </aside>
  );
}
