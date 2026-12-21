"use client";

import * as React from "react";

import { Badge } from "@/components/ui/badge";
import { Field, FieldDescription, FieldError, FieldLabel } from "@/components/ui/field";
import { Textarea } from "@/components/ui/textarea";
import type { ParsedCompanyScopeText } from "@/lib/company-scope";
import { tfNow } from "@/lib/i18n/now";
import type { CompanyScopeKind } from "@/lib/types";

const SCOPE_KIND_LABELS: Record<CompanyScopeKind, string> = {
  domain: tfNow("assets.i008", "域名"),
  ip: "IP",
  cidr: "CIDR",
  icp: "ICP",
  keyword: tfNow("tasks.i095", "关键词"),
};

export function ScopeTextEditor({
  id,
  value,
  onValueChange,
  parsed,
  label = tfNow("assets.col.scope", "资产范围"),
  description = tfNow("assets.i080", "每行一条，自动识别域名、IP、CIDR、ICP 备案和企业关键词。"),
}: {
  id: string;
  value: string;
  onValueChange: (value: string) => void;
  parsed: ParsedCompanyScopeText;
  label?: string;
  description?: string;
}) {
  const counts = React.useMemo(() => {
    const result = new Map<CompanyScopeKind, number>();
    for (const rule of parsed.rules) result.set(rule.kind, (result.get(rule.kind) ?? 0) + 1);
    return result;
  }, [parsed.rules]);

  return (
    <Field data-invalid={parsed.errors.length > 0}>
      <FieldLabel htmlFor={id}>{label}</FieldLabel>
      <FieldDescription>{description}</FieldDescription>
      <Textarea
        id={id}
        rows={8}
        value={value}
        aria-invalid={parsed.errors.length > 0}
        placeholder={tfNow(
          "assets.i081",
          "example.com\n203.0.113.10\n198.51.100.0/24\n京ICP备12345678号-1\n企业名称关键词",
        )}
        className="min-h-36 resize-y font-mono text-sm"
        onChange={(event) => onValueChange(event.target.value)}
      />
      {parsed.rules.length > 0 && (
        <div className="flex flex-wrap items-center gap-1.5 text-muted-foreground text-xs">
          <span>{tfNow("assets.i100", "已识别")} {parsed.rules.length} {tfNow("traffic.totalUnit", "条")}</span>
          {Object.entries(SCOPE_KIND_LABELS).map(([kind, kindLabel]) => {
            const count = counts.get(kind as CompanyScopeKind) ?? 0;
            return count > 0 ? (
              <Badge key={kind} variant="secondary" className="font-mono tabular-nums">
                {kindLabel} {count}
              </Badge>
            ) : null;
          })}
        </div>
      )}
      {parsed.errors.length > 0 && (
        <FieldError>
          {parsed.errors.slice(0, 5).map((item) => (
            <span key={`${item.line}-${item.error}`} className="block">
              {tfNow("shell.i288", "第 {n} 行：", { n: item.line })}{item.error}
            </span>
          ))}
          {parsed.errors.length > 5 && <span className="block">{tfNow("shell.i254", "另有")} {parsed.errors.length - 5} {tfNow("assets.i102", "行错误")}</span>}
        </FieldError>
      )}
    </Field>
  );
}
