"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

import { useT } from "@/lib/i18n/i18n-provider";

import { domainForPath } from "./console-nav";
import { useConsoleDomains } from "./use-console-domains";
import { useNavLabels } from "./use-nav-labels";

export function ConsoleMobileNav() {
  const pathname = usePathname();
  const { domainLabel } = useNavLabels();
  const { t } = useT();
  const domains = useConsoleDomains();
  const activeId = domainForPath(pathname, domains).domain.id;

  return (
    <nav className="c-mobile-nav" aria-label={t("shell.railDomain")}>
      {domains.map((domain) => {
        const Icon = domain.icon;
        return (
          <Link prefetch={false} key={domain.id} href={domain.home} data-active={domain.id === activeId}>
            <Icon aria-hidden />
            {domainLabel(domain)}
          </Link>
        );
      })}
    </nav>
  );
}
