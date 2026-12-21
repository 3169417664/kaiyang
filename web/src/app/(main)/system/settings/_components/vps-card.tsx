"use client";

import * as React from "react";

import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { useConfirm } from "@/components/ui/confirm-dialog";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import {
  Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle,
} from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";
import { api } from "@/lib/api";
import type { VPSHost, VPSInput } from "@/lib/types";

// VPS 跳板台账卡（移植自 ARTEX 0.4.8 的「系统配置 → VPS」）。
//
// 用途：登记一台自控 VPS 作为跳板/监听宿主。Agent 用 vps_exec 在它上面起
// frps、起反弹监听、当代理出口——比在目标机上硬开端口稳，也不暴露平台 IP。
//
// 安全语义（必须保持）：
//   - 私钥/口令只上行、不下行：接口回掩码，编辑时输入框留空即「保留原值」；
//   - 主机密钥 TOFU：首次连接记指纹，之后不一致直接拒绝（防中间人）。
export function VPSCard({ className }: { className?: string }) {
  const confirm = useConfirm();
  const [rows, setRows] = React.useState<VPSHost[]>([]);
  const [editing, setEditing] = React.useState<VPSHost | null>(null);
  const [open, setOpen] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  const [form, setForm] = React.useState<VPSInput>({
    label: "", host: "", port: 22, user: "root", ssh_key: "", ssh_password: "",
    key_path: "", note: "", prefer_callback: false, enabled: true,
  });

  const load = React.useCallback(() => {
    api.vpsList().then(setRows).catch(() => setRows([]));
  }, []);
  React.useEffect(load, [load]);

  function openNew() {
    setEditing(null);
    setForm({ label: "", host: "", port: 22, user: "root", ssh_key: "", ssh_password: "", key_path: "", note: "", prefer_callback: false, enabled: true });
    setOpen(true);
  }

  function openEdit(v: VPSHost) {
    setEditing(v);
    setForm({
      label: v.label, host: v.host, port: v.port, user: v.user,
      // 掩码态不回填：留空表示保留原值，输入新值才覆盖。
      ssh_key: "", ssh_password: "", key_path: v.key_path, note: v.note,
      prefer_callback: v.prefer_callback, enabled: v.enabled,
    });
    setOpen(true);
  }

  async function save() {
    if (!form.host?.trim()) {
      toast.error("主机不能为空");
      return;
    }
    setBusy(true);
    try {
      if (editing) {
        await api.vpsUpdate(editing.id, form);
        toast.success("已更新");
      } else {
        await api.vpsCreate(form);
        toast.success("已登记");
      }
      setOpen(false);
      load();
    } catch (e) {
      toast.error((e as Error).message || "保存失败");
    } finally {
      setBusy(false);
    }
  }

  async function check(v: VPSHost) {
    setBusy(true);
    try {
      const r = await api.vpsCheck(v.id);
      if (r.ok) toast.success(`${v.label || v.host}：${r.message}`);
      else toast.error(`${v.label || v.host}：${r.message}`);
      load();
    } catch (e) {
      toast.error((e as Error).message || "探活失败");
    } finally {
      setBusy(false);
    }
  }

  async function remove(v: VPSHost) {
    const ok = await confirm({
      title: `删除 VPS「${v.label || v.host}」？`,
      description: "已托管在该行的私钥/口令会一并删除。",
      confirmText: "删除",
      destructive: true,
    });
    if (!ok) return;
    setBusy(true);
    try {
      await api.vpsDelete(v.id);
      toast.success("已删除");
      load();
    } catch (e) {
      toast.error((e as Error).message || "删除失败");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Card className={className}>
      <CardHeader>
        <div className="flex items-start justify-between gap-3">
          <div>
            <CardTitle className="text-base">VPS 跳板</CardTitle>
            <CardDescription>
              登记自控 VPS 供 Agent 经 vps_exec 执行命令（起 frps / 反弹监听 / 作出口）。
              私钥与口令由平台托管，接口只回掩码；首次连接记录主机密钥指纹，之后不一致会拒绝连接。
            </CardDescription>
          </div>
          <Button size="sm" onClick={openNew}>登记 VPS</Button>
        </div>
      </CardHeader>
      <CardContent>
        {rows.length === 0 ? (
          <p className="text-muted-foreground text-sm">还没有登记 VPS。装一台自控机器（建议境外/独立 IP）后在这里登记，Agent 才能用它做跳板。</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="text-muted-foreground text-xs">
                <tr className="border-b">
                  <th className="py-2 text-left font-medium">名称</th>
                  <th className="py-2 text-left font-medium">地址</th>
                  <th className="py-2 text-left font-medium">凭据</th>
                  <th className="py-2 text-left font-medium">状态</th>
                  <th className="py-2 text-right font-medium">操作</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((v) => (
                  <tr key={v.id} className="border-b last:border-0">
                    <td className="py-2">{v.label || v.host}</td>
                    <td className="py-2 font-mono text-xs">{v.user}@{v.host}:{v.port}</td>
                    <td className="py-2 text-xs">
                      {v.has_key ? "私钥" : v.has_password ? "口令" : "无凭据"}
                      {v.key_path ? "（路径）" : ""}
                    </td>
                    <td className="py-2 text-xs">
                      {v.last_check_at && v.last_check_at !== "1970-01-01T00:00:00Z"
                        ? (v.last_check_ok ? "可用" : `失败：${v.last_check_msg}`)
                        : "未探活"}
                    </td>
                    <td className="py-2 text-right">
                      <div className="flex justify-end gap-2">
                        <Button variant="outline" size="sm" disabled={busy} onClick={() => check(v)}>探活</Button>
                        <Button variant="outline" size="sm" onClick={() => openEdit(v)}>编辑</Button>
                        <Button variant="ghost" size="sm" disabled={busy} onClick={() => remove(v)}>删除</Button>
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        <Dialog open={open} onOpenChange={setOpen}>
          <DialogContent className="sm:max-w-lg">
            <DialogHeader>
              <DialogTitle>{editing ? "编辑 VPS" : "登记 VPS"}</DialogTitle>
              <DialogDescription>
                私钥/口令保存后不再回显；编辑时留空表示保留原值。
              </DialogDescription>
            </DialogHeader>
            <div className="grid gap-3">
              <div className="grid grid-cols-2 gap-3">
                <div className="space-y-1.5">
                  <Label htmlFor="vps-label">名称</Label>
                  <Input id="vps-label" value={form.label ?? ""} placeholder="jp-vps-1"
                    onChange={(e) => setForm((f) => ({ ...f, label: e.target.value }))} />
                </div>
                <div className="space-y-1.5">
                  <Label htmlFor="vps-host">主机</Label>
                  <Input id="vps-host" value={form.host ?? ""} placeholder="1.2.3.4"
                    onChange={(e) => setForm((f) => ({ ...f, host: e.target.value }))} />
                </div>
                <div className="space-y-1.5">
                  <Label htmlFor="vps-port">端口</Label>
                  <Input id="vps-port" type="number" value={form.port ?? 22}
                    onChange={(e) => setForm((f) => ({ ...f, port: Number(e.target.value) || 22 }))} />
                </div>
                <div className="space-y-1.5">
                  <Label htmlFor="vps-user">用户</Label>
                  <Input id="vps-user" value={form.user ?? ""} placeholder="root"
                    onChange={(e) => setForm((f) => ({ ...f, user: e.target.value }))} />
                </div>
              </div>
              <div className="space-y-1.5">
                <Label htmlFor="vps-key">SSH 私钥</Label>
                <textarea id="vps-key" rows={5}
                  className="border-input bg-background w-full rounded-md border p-2 font-mono text-xs"
                  placeholder={editing?.has_key ? "已保存（留空即保留）" : "-----BEGIN OPENSSH PRIVATE KEY-----"}
                  value={form.ssh_key ?? ""}
                  onChange={(e) => setForm((f) => ({ ...f, ssh_key: e.target.value }))} />
              </div>
              <div className="grid grid-cols-2 gap-3">
                <div className="space-y-1.5">
                  <Label htmlFor="vps-pw">登录口令（可选）</Label>
                  <Input id="vps-pw" type="password" value={form.ssh_password ?? ""}
                    placeholder={editing?.has_password ? "已保存（留空即保留）" : "与私钥二选一"}
                    onChange={(e) => setForm((f) => ({ ...f, ssh_password: e.target.value }))} />
                </div>
                <div className="space-y-1.5">
                  <Label htmlFor="vps-keypath">密钥文件路径（可选）</Label>
                  <Input id="vps-keypath" value={form.key_path ?? ""} placeholder="/root/.ssh/id_ed25519"
                    onChange={(e) => setForm((f) => ({ ...f, key_path: e.target.value }))} />
                </div>
              </div>
              <div className="flex items-center gap-2">
                <Switch checked={form.enabled ?? true}
                  onCheckedChange={(v) => setForm((f) => ({ ...f, enabled: v }))} id="vps-enabled" />
                <Label htmlFor="vps-enabled">启用</Label>
              </div>
            </div>
            <DialogFooter>
              <Button variant="outline" onClick={() => setOpen(false)}>取消</Button>
              <Button onClick={save} disabled={busy}>{busy ? "保存中…" : "保存"}</Button>
            </DialogFooter>
          </DialogContent>
        </Dialog>
      </CardContent>
    </Card>
  );
}
