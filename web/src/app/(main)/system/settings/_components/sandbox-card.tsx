"use client";

import * as React from "react";

import { Loader2Icon, ShieldCheckIcon } from "lucide-react";
import { toast } from "sonner";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Switch } from "@/components/ui/switch";
import { api } from "@/lib/api";
import type { SandboxStatus } from "@/lib/types";
import { cn } from "@/lib/utils";

const modeLabel: Record<string, string> = { off: "关闭", warn: "警告", enforce: "强制" };

/** 任务执行沙箱（bubblewrap）三档设置。 */
export function SandboxCard({ className }: { className?: string }) {
  const [status, setStatus] = React.useState<SandboxStatus | null>(null);
  const [mode, setMode] = React.useState<"off" | "warn" | "enforce">("warn");
  const [hostLane, setHostLane] = React.useState(true);
  const [bwrapPath, setBwrapPath] = React.useState("");
  const [loading, setLoading] = React.useState(true);
  const [saving, setSaving] = React.useState(false);

  const load = React.useCallback(() => {
    api
      .sandboxStatus()
      .then((s) => {
        setStatus(s);
        setMode(s.mode);
        setHostLane(s.host_lane);
        setBwrapPath(s.bwrap_path ?? "");
      })
      .catch(() => {})
      .finally(() => setLoading(false));
  }, []);

  React.useEffect(load, [load]);

  async function save() {
    setSaving(true);
    try {
      const s = await api.saveSandbox({ mode, host_lane: hostLane, bwrap_path: bwrapPath.trim() });
      setStatus(s);
      toast.success("沙箱设置已保存");
    } catch (e) {
      toast.error(`保存失败：${(e as Error).message}`);
    } finally {
      setSaving(false);
    }
  }

  const healthy = status?.bwrap_ok;
  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle className="flex items-center gap-2 text-base">
          <ShieldCheckIcon className="size-4" /> 任务执行沙箱
          {!loading && (
            <Badge variant={healthy ? "secondary" : "outline"} className="ml-auto px-1.5 py-0 text-[10px]">
              {modeLabel[mode] ?? mode} · bwrap {healthy ? "就绪" : "不可用"}
            </Badge>
          )}
        </CardTitle>
        <CardDescription className="text-xs">
          目标给出的仓库、pickle/pyc、构建脚本、PoC 与私有 SDK 在 bubblewrap 一次性命名空间内执行；
          纯 nmap/masscan 端口扫描走宿主 lane 保留原始网络能力。关闭/警告/强制三档可热切换。
        </CardDescription>
      </CardHeader>
      <CardContent className="grid gap-4">
        <div className="grid gap-2 sm:grid-cols-[1fr_auto] sm:items-end">
          <div className="grid gap-1.5">
            <Label className="text-xs">模式</Label>
            <Select value={mode} onValueChange={(v) => setMode(v as typeof mode)} disabled={loading || saving}>
              <SelectTrigger className="w-full"><SelectValue /></SelectTrigger>
              <SelectContent>
                <SelectItem value="off">关闭（兼容旧部署，不做隔离）</SelectItem>
                <SelectItem value="warn">警告（优先沙箱，bwrap 不可用时告警回退）</SelectItem>
                <SelectItem value="enforce">强制（bwrap 不可用时拒绝执行）</SelectItem>
              </SelectContent>
            </Select>
          </div>
          <Button size="sm" onClick={() => void save()} disabled={loading || saving}>
            {saving && <Loader2Icon className="mr-1 size-3 animate-spin" />} 保存
          </Button>
        </div>

        <div className="flex items-center justify-between gap-3">
          <div className="grid gap-0.5">
            <Label htmlFor="sb-hostlane" className="text-sm">host lane（纯端口扫描）</Label>
            <p className="text-muted-foreground text-xs">
              只放行无 shell 元字符的 nmap/masscan 直连宿主，保留 raw socket 与扫描性能；其余命令全部进沙箱。
            </p>
          </div>
          <Switch id="sb-hostlane" checked={hostLane} onCheckedChange={setHostLane} disabled={loading || saving} />
        </div>

        <div className="grid gap-1.5">
          <Label htmlFor="sb-bwrap" className="text-xs">bwrap 路径（可选，空=自动查找）</Label>
          <Input
            id="sb-bwrap" value={bwrapPath} onChange={(e) => setBwrapPath(e.target.value)}
            placeholder="/usr/bin/bwrap" className="font-mono text-xs" disabled={loading || saving}
          />
        </div>

        {status?.bwrap_error && (
          <p className="text-destructive text-xs break-all">{status.bwrap_error}</p>
        )}
        <p className={cn("text-muted-foreground text-xs", mode === "off" && "opacity-60")}>
          {mode === "off"
            ? "当前未隔离：目标产物会在宿主环境执行，仅建议在完全可信的靶场使用。"
            : "沙箱保留目标网络能力，因此 sqlmap/nuclei/OOB/反连仍可用；平台密钥、/app、docker.sock 不挂载。"}
        </p>
      </CardContent>
    </Card>
  );
}
