"use client";

import * as React from "react";

import { ListPlusIcon } from "lucide-react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { api } from "@/lib/api";
import { tfNow } from "@/lib/i18n/now";

// 批量建任务（S2 下放自内部版）：每行一个目标；行内可用 "描述 | 目标" 覆盖共享目标。
// 逐条创建，单条失败不影响其他条目；创建后与单任务走同一 launchTask。
export function BatchCreateDialog({ onCreated }: { onCreated: () => void }) {
  const [open, setOpen] = React.useState(false);
  const [text, setText] = React.useState("");
  const [sharedGoal, setSharedGoal] = React.useState("");
  const [autopilot, setAutopilot] = React.useState(false);
  const [busy, setBusy] = React.useState(false);

  const lines = text
    .split("\n")
    .map((l) => l.trim())
    .filter(Boolean);

  const submit = async () => {
    if (lines.length === 0) {
      toast.error(tfNow("tasks.i001", "至少填一行目标"));
      return;
    }
    const items = lines.map((line) => {
      const [description, goal] = line.split("|").map((x) => x.trim());
      return { description, goal: goal || undefined };
    });
    setBusy(true);
    try {
      const r = await api.createTasksBatch({ items, shared_goal: sharedGoal.trim() || undefined, autopilot });
      const failed = r.items.filter((i) => i.error);
      if (failed.length) {
        toast.warning(
          tfNow("tasks.i002", "已创建 {created}/{total}；失败：{join}", {
            created: r.created,
            total: r.total,
            join: failed
              .slice(0, 3)
              .map((f) => `#${f.index + 1} ${f.error}`)
              .join("；"),
          }),
        );
      } else {
        toast.success(tfNow("tasks.i003", "已创建 {created} 个任务", { created: r.created }));
      }
      setOpen(false);
      setText("");
      onCreated();
    } catch (e) {
      toast.error(tfNow("tasks.i004", "批量创建失败：{e}", { e: String(e) }));
    } finally {
      setBusy(false);
    }
  };

  return (
    <Dialog open={open} onOpenChange={setOpen}>
      <DialogTrigger asChild>
        <Button size="sm" variant="outline">
          <ListPlusIcon className="size-4" /> {tfNow("tasks.i005", "批量建任务")}
        </Button>
      </DialogTrigger>
      <DialogContent className="sm:max-w-lg">
        <DialogHeader>
          <DialogTitle>{tfNow("tasks.i005", "批量建任务")}</DialogTitle>
          <DialogDescription>
            {tfNow("tasks.i748", "每行一个目标，格式「描述 | 目标」；只写描述时使用下方共享目标。逐条创建，失败行会单独提示。")}
          </DialogDescription>
        </DialogHeader>
        <div className="space-y-3">
          <div className="space-y-1.5">
            <Label>{tfNow("tasks.i006", "目标列表")}</Label>
            <Textarea
              rows={8}
              value={text}
              onChange={(e) => setText(e.target.value)}
              placeholder={tfNow(
                "tasks.i007",
                "https://a.example.com | 拿下该站管理员权限\nhttps://b.example.com | 验证未授权访问",
              )}
            />
          </div>
          <div className="space-y-1.5">
            <Label>{tfNow("tasks.i008", "共享目标（可选）")}</Label>
            <Input
              value={sharedGoal}
              onChange={(e) => setSharedGoal(e.target.value)}
              placeholder={tfNow("tasks.i009", "例如：完成授权范围内的漏洞验证")}
            />
          </div>
          <label className="flex items-center gap-2 text-xs text-muted-foreground">
            <input type="checkbox" checked={autopilot} onChange={(e) => setAutopilot(e.target.checked)} />
            {tfNow("tasks.i749", "新建任务立即开启自主推进")}
          </label>
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={() => setOpen(false)}>
            {tfNow("common.cancel", "取消")}
          </Button>
          <Button onClick={() => void submit()} disabled={busy}>
            {busy
              ? tfNow("tasks.i010", "创建中…")
              : tfNow("tasks.i011", "创建 {length} 个任务", { length: lines.length })}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
