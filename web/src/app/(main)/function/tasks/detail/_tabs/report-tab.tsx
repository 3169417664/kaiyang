"use client";

import * as React from "react";

import { CheckIcon, CopyIcon, FileDownIcon, FileTextIcon } from "lucide-react";
import { toast } from "sonner";

import { Markdown } from "@/components/markdown";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Spinner } from "@/components/ui/spinner";
import { api } from "@/lib/api";
import { tfNow } from "@/lib/i18n/now";
import type { ReportTemplate } from "@/lib/types";
import { copyText } from "@/lib/utils";

export function ReportTab({ taskId }: { taskId: string }) {
  const [report, setReport] = React.useState<string>("");
  const [loading, setLoading] = React.useState(true);
  const [copied, setCopied] = React.useState(false);
  const [exporting, setExporting] = React.useState(false);
  const [generating, setGenerating] = React.useState(false);
  const [templates, setTemplates] = React.useState<ReportTemplate[]>([]);
  const [templateId, setTemplateId] = React.useState<number>(0);
  const [includeFixed, setIncludeFixed] = React.useState(false);

  React.useEffect(() => {
    api.reportTemplates().then(setTemplates).catch(() => setTemplates([]));
  }, []);

  React.useEffect(() => {
    let active = true;
    setLoading(true);
    api
      .report(taskId)
      .then((text) => {
        if (active) setReport(text);
      })
      .catch(() => {
        if (active) setReport("");
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [taskId]);

  async function copy() {
    if (!report) return;
    const ok = await copyText(report);
    if (ok) {
      setCopied(true);
      toast.success(tfNow("tasks.i245", "已复制 Markdown"));
      setTimeout(() => setCopied(false), 1500);
    } else {
      toast.error(tfNow("tasks.i246", "复制失败，请手动选择文本复制"));
    }
  }

  let content: React.ReactNode;
  if (loading) {
    content = (
      <div className="flex flex-col items-center justify-center gap-2 rounded-md border border-dashed py-16 text-muted-foreground text-sm">
        <FileTextIcon className="size-8 opacity-40" />
        {tfNow("common.loading", "加载中…")}
      </div>
    );
  } else if (report) {
    content = (
      <div className="max-h-[60vh] overflow-auto rounded-md border bg-muted/20 p-4">
        <Markdown text={report} />
      </div>
    );
  } else {
    content = (
      <div className="flex flex-col items-center justify-center gap-2 rounded-md border border-dashed py-16 text-muted-foreground text-sm">
        <FileTextIcon className="size-8 opacity-40" />
        {tfNow("tasks.i679", "暂无报告")}
      </div>
    );
  }

  return (
    <Card>
      <CardHeader className="flex-row items-center justify-between">
        <CardTitle className="flex items-center gap-2 text-sm">
          <FileTextIcon className="size-4" /> {tfNow("tasks.i680", "渗透测试报告（Markdown）")}
        </CardTitle>
        <div className="flex flex-wrap items-center gap-2">
          <select
            className="h-7 rounded-md border bg-background px-2 text-sm"
            value={templateId}
            onChange={(e) => setTemplateId(Number(e.target.value) || 0)}
            title="报告模板"
          >
            <option value={0}>默认设置</option>
            {templates.map((t) => (
              <option key={t.id} value={t.id}>{t.name}</option>
            ))}
          </select>
          <label className="flex items-center gap-1 text-xs text-muted-foreground">
            <input type="checkbox" checked={includeFixed} onChange={(e) => setIncludeFixed(e.target.checked)} />
            含已修复
          </label>
          <Button
            size="sm"
            disabled={generating}
            onClick={async () => {
              setGenerating(true);
              try {
                const statuses = includeFixed ? ["confirmed", "resolved", "fixed"] : ["confirmed"];
                const r = await api.generateReport(taskId, undefined, undefined, templateId, statuses);
                toast.success(`已提交交付报告生成（#${r.report_id}），请到「系统 → 报告管理」下载`);
              } catch (e) {
                toast.error(`生成失败：${(e as Error).message}`);
              } finally {
                setGenerating(false);
              }
            }}
          >
            {generating ? <Spinner data-icon="inline-start" /> : <FileTextIcon />}
            {generating ? "提交中…" : "生成交付报告"}
          </Button>
          {report && (
            <Button size="sm" variant="outline" onClick={copy}>
              {copied ? <CheckIcon /> : <CopyIcon />} {tfNow("shell.i069", "复制")}
            </Button>
          )}
          {report && (
            <Button
              size="sm"
              variant="outline"
              disabled={exporting}
              onClick={async () => {
                setExporting(true);
                try {
                  await api.downloadTaskDocx(taskId);
                  toast.success(tfNow("findings.i030", "Word 已开始下载（含证据附件，文件较大请稍候）"));
                } catch (e) {
                  toast.error(tfNow("findings.i031", "导出失败：{message}", { message: (e as Error).message }));
                } finally {
                  setExporting(false);
                }
              }}
            >
              {exporting ? <Spinner data-icon="inline-start" /> : <FileDownIcon />}{" "}
              {exporting ? tfNow("fd.exporting", "导出中…") : tfNow("fd.exportWord", "导出 Word")}
            </Button>
          )}
        </div>
      </CardHeader>
      <CardContent>{content}</CardContent>
    </Card>
  );
}
