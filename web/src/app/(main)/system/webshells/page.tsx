"use client";

import * as React from "react";

import {
  EyeIcon,
  HeartPulseIcon,
  Link2Icon,
  Loader2Icon,
  PencilIcon,
  PlayIcon,
  PlusIcon,
  RefreshCwIcon,
  ScrollTextIcon,
  SearchIcon,
  Trash2Icon,
} from "lucide-react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Checkbox } from "@/components/ui/checkbox";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Textarea } from "@/components/ui/textarea";
import { PageHeader } from "@/components/page-header";
import { useConfirm } from "@/components/ui/confirm-dialog";
import { api } from "@/lib/api";
import type { WebShellAuditEntry, WebShellRow, WebShellStats } from "@/lib/types";

// WebShell 台账（上游 v0.4.124）：登记/列表/详情/编辑/删除/执行/探活/审计/
// 资产关联。必须绑定任务并勾选已授权；请求模板加密存保险库（永不回显）；
// 执行统一走平台出口链；探活以「随机标记回显」为准，200 但无标记按失联计。
export default function WebShellsPage() {
  const confirm = useConfirm();
  const [rows, setRows] = React.useState<WebShellRow[]>([]);
  const [stats, setStats] = React.useState<WebShellStats | null>(null);
  const [loading, setLoading] = React.useState(true);
  const [probing, setProbing] = React.useState(false);
  const [q, setQ] = React.useState("");
  const [status, setStatus] = React.useState<"all" | "alive" | "dead" | "unchecked">("all");
  const [taskFilter, setTaskFilter] = React.useState("all");

  const [addOpen, setAddOpen] = React.useState(false);
  const [saving, setSaving] = React.useState(false);
  const [form, setForm] = React.useState({
    task_id: "",
    asset_id: "",
    name: "",
    url: "",
    method: "POST",
    body_template: "cmd={cmd}",
    encoding: "raw",
    kind: "",
    note: "",
    authorized: false,
  });

  const [exec, setExec] = React.useState<WebShellRow | null>(null);
  const [command, setCommand] = React.useState("");
  const [output, setOutput] = React.useState("");
  const [running, setRunning] = React.useState(false);

  const [edit, setEdit] = React.useState<WebShellRow | null>(null);
  const [editSaving, setEditSaving] = React.useState(false);
  const [editForm, setEditForm] = React.useState({
    name: "",
    url: "",
    method: "POST",
    encoding: "raw",
    kind: "",
    host: "",
    os: "",
    privilege: "",
    path: "",
    note: "",
    body_template: "",
  });

  const [detail, setDetail] = React.useState<WebShellRow | null>(null);
  const [auditFor, setAuditFor] = React.useState<WebShellRow | null>(null);
  const [audit, setAudit] = React.useState<WebShellAuditEntry[] | null>(null);
  const [assetFor, setAssetFor] = React.useState<WebShellRow | null>(null);
  const [assetID, setAssetID] = React.useState("");
  const [assetSaving, setAssetSaving] = React.useState(false);

  const load = React.useCallback(async () => {
    setLoading(true);
    try {
      const r = await api.webshells({
        q: q.trim() || undefined,
        status: status === "all" ? undefined : status,
        task_id: taskFilter === "all" ? undefined : Number(taskFilter),
      });
      setRows(r.webshells ?? []);
      setStats(r.stats ?? null);
    } catch (e) {
      toast.error(`加载失败：${String(e)}`);
    } finally {
      setLoading(false);
    }
  }, [q, status, taskFilter]);

  React.useEffect(() => {
    const t = window.setTimeout(() => void load(), 250);
    return () => window.clearTimeout(t);
  }, [load]);

  const probeOne = async (r: WebShellRow) => {
    try {
      const res = await api.probeWebshell(r.id);
      if (res.alive) toast.success(`WebShell#${r.id} 存活`);
      else toast.error(`WebShell#${r.id} 失联：${res.error || res.status}`);
      void load();
    } catch (e) {
      toast.error(`探活失败：${String(e)}`);
    }
  };

  const probeAll = async () => {
    if (probing) return;
    setProbing(true);
    try {
      const res = await api.probeAllWebshells();
      const alive = res.items.filter((i) => i.alive).length;
      toast.success(`探活完成：${alive}/${res.items.length} 存活`);
      void load();
    } catch (e) {
      toast.error(`批量探活失败：${String(e)}`);
    } finally {
      setProbing(false);
    }
  };

  const add = async () => {
    if (!form.authorized) {
      toast.error("必须勾选“已授权”");
      return;
    }
    setSaving(true);
    try {
      await api.createWebshell({
        task_id: Number(form.task_id) || 0,
        asset_id: form.asset_id ? Number(form.asset_id) : undefined,
        name: form.name.trim() || form.url.trim(),
        url: form.url.trim(),
        method: form.method,
        body_template: form.body_template,
        encoding: form.encoding as "raw" | "base64",
        kind: form.kind,
        note: form.note,
        authorized: true,
      });
      toast.success("已登记（模板已加密入库）");
      setAddOpen(false);
      setForm({
        task_id: "",
        asset_id: "",
        name: "",
        url: "",
        method: "POST",
        body_template: "cmd={cmd}",
        encoding: "raw",
        kind: "",
        note: "",
        authorized: false,
      });
      void load();
    } catch (e) {
      toast.error(`登记失败：${String(e)}`);
    } finally {
      setSaving(false);
    }
  };

  const openEdit = (r: WebShellRow) => {
    setEdit(r);
    setEditForm({
      name: r.name,
      url: r.url,
      method: r.method,
      encoding: r.encoding,
      kind: r.kind || "",
      host: r.host || "",
      os: r.os || "",
      privilege: r.privilege || "",
      path: r.path || "",
      note: r.note || "",
      body_template: "",
    });
  };

  const saveEdit = async () => {
    if (!edit) return;
    setEditSaving(true);
    try {
      await api.updateWebshell(edit.id, {
        name: editForm.name,
        url: editForm.url,
        method: editForm.method,
        encoding: editForm.encoding as "raw" | "base64",
        kind: editForm.kind,
        host: editForm.host,
        os: editForm.os,
        privilege: editForm.privilege,
        path: editForm.path,
        note: editForm.note,
        ...(editForm.body_template.trim() ? { body_template: editForm.body_template } : {}),
      });
      toast.success("已保存");
      setEdit(null);
      void load();
    } catch (e) {
      toast.error(`保存失败：${String(e)}`);
    } finally {
      setEditSaving(false);
    }
  };

  const run = async () => {
    if (!exec || !command.trim() || running) return;
    setRunning(true);
    try {
      const r = await api.execWebshell(exec.id, command);
      setOutput(`status=${r.status}\n\n${r.body}`);
      toast.success("已执行（写入审计）");
    } catch (e) {
      toast.error(`执行失败：${String(e)}`);
    } finally {
      setRunning(false);
    }
  };

  const del = async (r: WebShellRow) => {
    const ok = await confirm({
      title: `删除 WebShell#${r.id}？`,
      description: "执行审计会保留；请求模板将一并清理，删除后不可恢复。",
      confirmText: "删除",
      destructive: true,
    });
    if (!ok) return;
    try {
      await api.deleteWebshell(r.id);
      void load();
    } catch (e) {
      toast.error(`删除失败：${String(e)}`);
    }
  };

  const showAudit = async (r: WebShellRow) => {
    setAuditFor(r);
    setAudit(null);
    try {
      const a = await api.webshellAudit(r.id);
      setAudit(a.audit ?? []);
    } catch (e) {
      toast.error(`读取审计失败：${String(e)}`);
      setAudit([]);
    }
  };

  const saveAsset = async () => {
    if (!assetFor) return;
    const id = Number(assetID);
    if (!id) {
      toast.error("请输入资产 ID");
      return;
    }
    setAssetSaving(true);
    try {
      await api.registerWebshellAsset(assetFor.id, id);
      toast.success(`已关联资产 #${id}`);
      setAssetFor(null);
      void load();
    } catch (e) {
      toast.error(`关联失败：${String(e)}`);
    } finally {
      setAssetSaving(false);
    }
  };

  const aliveState = (r: WebShellRow) => {
    if (!r.last_checked_at) return <span className="text-muted-foreground">未探活</span>;
    const ok = !!r.last_status && r.last_status >= 200 && r.last_status < 400 && !r.last_error;
    return (
      <span className={ok ? "text-emerald-600" : "text-destructive"} title={r.last_error || ""}>
        {ok ? "存活" : "失联"}
        <span className="ml-1 font-mono text-[10px]">{r.last_status || ""}</span>
      </span>
    );
  };

  return (
    <div className="flex min-w-0 flex-1 flex-col gap-4">
      <PageHeader
        eyebrow="作战"
        title="WebShell 台账"
        description="已获取 WebShell 的统一台账：登记与执行需绑定任务并确认授权；请求模板加密存保险库，执行统一走平台出口链。探活以「随机标记回显」为准，200 但无标记按失联计。"
        actions={
          <>
            <span className="hidden items-center gap-2 text-xs text-muted-foreground sm:flex">
              <span className="inline-flex items-center gap-1">
                <HeartPulseIcon className="size-3.5 text-emerald-600" /> 存活 {stats?.alive ?? "—"}
              </span>
              <span>失联 {stats?.dead ?? "—"}</span>
              <span>未探活 {stats?.unchecked ?? "—"}</span>
            </span>
            <Button variant="outline" onClick={() => void probeAll()} disabled={probing}>
              {probing ? <Loader2Icon className="size-4 animate-spin" /> : <HeartPulseIcon className="size-4" />}
              全部探活
            </Button>
            <Button variant="outline" size="icon" onClick={() => void load()} disabled={loading} title="刷新">
              <RefreshCwIcon className={loading ? "size-4 animate-spin" : "size-4"} />
            </Button>
            <Button onClick={() => setAddOpen(true)}>
              <PlusIcon className="size-4" /> 登记 WebShell
            </Button>
          </>
        }
      />

      <Card>
        <CardContent className="space-y-3 overflow-x-auto pt-4">
          <div className="flex flex-wrap items-center gap-2">
            <div className="relative min-w-[12rem] flex-1">
              <SearchIcon className="pointer-events-none absolute top-2.5 left-2 size-4 text-muted-foreground" />
              <Input
                value={q}
                onChange={(e) => setQ(e.target.value)}
                placeholder="搜索名称 / URL / 主机 / 备注 / 路径"
                className="pl-8"
              />
            </div>
            <Select value={status} onValueChange={(v) => setStatus(v as typeof status)}>
              <SelectTrigger className="w-32">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="all">全部状态</SelectItem>
                <SelectItem value="alive">存活</SelectItem>
                <SelectItem value="dead">失联</SelectItem>
                <SelectItem value="unchecked">未探活</SelectItem>
              </SelectContent>
            </Select>
            {stats && Object.keys(stats.by_task).length > 1 && (
              <Select value={taskFilter} onValueChange={setTaskFilter}>
                <SelectTrigger className="w-40">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="all">全部任务</SelectItem>
                  {Object.entries(stats.by_task).map(([tid, n]) => (
                    <SelectItem key={tid} value={tid}>
                      任务 #{tid}（{n}）
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            )}
          </div>

          <table className="w-full text-sm">
            <thead className="border-b text-muted-foreground">
              <tr className="text-left">
                <th className="py-2 pr-4 font-medium">ID</th>
                <th className="py-2 pr-4 font-medium">名称 / 类型</th>
                <th className="py-2 pr-4 font-medium">主机 / 权限</th>
                <th className="py-2 pr-4 font-medium">URL</th>
                <th className="py-2 pr-4 font-medium">任务</th>
                <th className="py-2 pr-4 font-medium">探活</th>
                <th className="py-2 pr-4 text-right font-medium">操作</th>
              </tr>
            </thead>
            <tbody>
              {loading ? (
                <tr>
                  <td colSpan={7} className="py-8 text-center text-muted-foreground">
                    加载中…
                  </td>
                </tr>
              ) : rows.length === 0 ? (
                <tr>
                  <td colSpan={7} className="py-8 text-center text-muted-foreground">
                    暂无登记。
                  </td>
                </tr>
              ) : (
                rows.map((r) => (
                  <tr key={r.id} className="border-b last:border-0">
                    <td className="py-2 pr-4 font-mono text-xs">#{r.id}</td>
                    <td className="max-w-[12rem] py-2 pr-4">
                      <button
                        type="button"
                        className="block max-w-full truncate text-left font-medium hover:underline"
                        title={r.note || r.name}
                        onClick={() => setDetail(r)}
                      >
                        {r.name}
                      </button>
                      <div className="truncate text-[10px] text-muted-foreground">
                        {[r.kind, r.path, r.asset_id ? `资产#${r.asset_id}` : ""].filter(Boolean).join(" · ") || "—"}
                      </div>
                    </td>
                    <td className="max-w-[10rem] py-2 pr-4 text-xs">
                      <div className="truncate font-mono" title={r.host}>
                        {r.host || "—"}
                      </div>
                      <div className="truncate text-[10px] text-muted-foreground">
                        {[r.os, r.privilege].filter(Boolean).join(" · ") || "—"}
                      </div>
                    </td>
                    <td className="max-w-[14rem] py-2 pr-4">
                      <div className="truncate font-mono text-xs" title={`${r.method} ${r.url}`}>
                        {r.method} {r.url}
                      </div>
                    </td>
                    <td className="py-2 pr-4 text-xs">
                      #{r.task_id}
                      <span className="ml-1 text-[10px] text-muted-foreground">{r.source || "manual"}</span>
                    </td>
                    <td className="py-2 pr-4 text-xs">{aliveState(r)}</td>
                    <td className="py-2 pr-4">
                      <div className="flex justify-end gap-1">
                        <Button variant="ghost" size="icon" title="探活" onClick={() => void probeOne(r)}>
                          <HeartPulseIcon className="size-4" />
                        </Button>
                        <Button variant="ghost" size="icon" title="详情" onClick={() => setDetail(r)}>
                          <EyeIcon className="size-4" />
                        </Button>
                        <Button variant="ghost" size="icon" title="编辑" onClick={() => openEdit(r)}>
                          <PencilIcon className="size-4" />
                        </Button>
                        <Button
                          variant="ghost"
                          size="icon"
                          title="执行"
                          onClick={() => {
                            setExec(r);
                            setCommand("");
                            setOutput("");
                          }}
                        >
                          <PlayIcon className="size-4" />
                        </Button>
                        <Button
                          variant="ghost"
                          size="icon"
                          title="关联资产"
                          onClick={() => {
                            setAssetFor(r);
                            setAssetID(r.asset_id ? String(r.asset_id) : "");
                          }}
                        >
                          <Link2Icon className="size-4" />
                        </Button>
                        <Button variant="ghost" size="icon" title="审计" onClick={() => void showAudit(r)}>
                          <ScrollTextIcon className="size-4" />
                        </Button>
                        <Button variant="ghost" size="icon" title="删除" onClick={() => void del(r)}>
                          <Trash2Icon className="size-4 text-destructive" />
                        </Button>
                      </div>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </CardContent>
      </Card>

      {/* 登记 */}
      <Dialog open={addOpen} onOpenChange={setAddOpen}>
        <DialogContent className="sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>登记 WebShell</DialogTitle>
            <DialogDescription>
              仅用于书面授权主机。模板里用 <code>{"{cmd}"}</code> 或 <code>{"{b64}"}</code> 占位；GET 型
              shell 可把占位符只写在 URL 上、请求体留空。模板加密存保险库，保存后不再回显。
            </DialogDescription>
          </DialogHeader>
          <div className="grid max-h-[70vh] gap-3 overflow-auto pr-1">
            <div className="grid grid-cols-2 gap-3">
              <div className="space-y-1.5">
                <Label>任务 ID</Label>
                <Input value={form.task_id} onChange={(e) => setForm({ ...form, task_id: e.target.value })} placeholder="必填" />
              </div>
              <div className="space-y-1.5">
                <Label>资产 ID（可选）</Label>
                <Input value={form.asset_id} onChange={(e) => setForm({ ...form, asset_id: e.target.value })} />
              </div>
            </div>
            <div className="space-y-1.5">
              <Label>名称</Label>
              <Input
                value={form.name}
                onChange={(e) => setForm({ ...form, name: e.target.value })}
                placeholder="例如：shop-admin-upload"
              />
            </div>
            <div className="space-y-1.5">
              <Label>URL</Label>
              <Input
                value={form.url}
                onChange={(e) => setForm({ ...form, url: e.target.value })}
                placeholder="https://target/uploads/x.php"
                className="font-mono text-xs"
              />
            </div>
            <div className="grid grid-cols-2 gap-3">
              <div className="space-y-1.5">
                <Label>方法</Label>
                <Select value={form.method} onValueChange={(v) => setForm({ ...form, method: v })}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="POST">POST</SelectItem>
                    <SelectItem value="GET">GET</SelectItem>
                  </SelectContent>
                </Select>
              </div>
              <div className="space-y-1.5">
                <Label>编码</Label>
                <Select value={form.encoding} onValueChange={(v) => setForm({ ...form, encoding: v })}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="raw">raw</SelectItem>
                    <SelectItem value="base64">base64</SelectItem>
                  </SelectContent>
                </Select>
              </div>
            </div>
            <div className="space-y-1.5">
              <Label>请求体模板（GET 型可留空，占位符写 URL）</Label>
              <Textarea
                rows={4}
                className="font-mono text-xs"
                value={form.body_template}
                onChange={(e) => setForm({ ...form, body_template: e.target.value })}
              />
            </div>
            <div className="grid grid-cols-2 gap-3">
              <div className="space-y-1.5">
                <Label>类型（可选）</Label>
                <Input value={form.kind} onChange={(e) => setForm({ ...form, kind: e.target.value })} placeholder="php / jsp / aspx" />
              </div>
              <div className="space-y-1.5">
                <Label>备注（可选）</Label>
                <Input value={form.note} onChange={(e) => setForm({ ...form, note: e.target.value })} />
              </div>
            </div>
            <div className="flex items-center gap-2">
              <Checkbox checked={form.authorized} onCheckedChange={(v) => setForm({ ...form, authorized: !!v })} id="ws-auth" />
              <Label htmlFor="ws-auth">我确认该主机在书面授权范围内</Label>
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setAddOpen(false)}>
              取消
            </Button>
            <Button onClick={() => void add()} disabled={saving}>
              {saving ? "保存中…" : "保存"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* 详情 */}
      <Dialog open={!!detail} onOpenChange={(o) => !o && setDetail(null)}>
        <DialogContent className="sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>WebShell#{detail?.id} 详情</DialogTitle>
            <DialogDescription>请求模板已加密存储，本页只显示元数据。</DialogDescription>
          </DialogHeader>
          {detail && (
            <dl className="grid grid-cols-[7rem_1fr] gap-x-3 gap-y-2 text-sm">
              <dt className="text-muted-foreground">名称</dt>
              <dd>{detail.name}</dd>
              <dt className="text-muted-foreground">URL</dt>
              <dd className="break-all font-mono text-xs">{detail.url}</dd>
              <dt className="text-muted-foreground">方法 / 编码</dt>
              <dd>
                {detail.method} / {detail.encoding}
              </dd>
              <dt className="text-muted-foreground">任务 / 资产</dt>
              <dd>
                #{detail.task_id} / {detail.asset_id ? `#${detail.asset_id}` : "—"}
              </dd>
              <dt className="text-muted-foreground">主机 / 权限</dt>
              <dd>{[detail.host, detail.privilege].filter(Boolean).join(" / ") || "—"}</dd>
              <dt className="text-muted-foreground">类型 / 路径</dt>
              <dd>{[detail.kind, detail.path].filter(Boolean).join(" / ") || "—"}</dd>
              <dt className="text-muted-foreground">模板</dt>
              <dd>{detail.has_template ? "已加密存储" : "URL 占位符型（无请求体模板）"}</dd>
              <dt className="text-muted-foreground">最近探活</dt>
              <dd>
                {detail.last_checked_at ? new Date(detail.last_checked_at).toLocaleString("zh-CN") : "—"}
                {detail.last_error ? <span className="ml-1 text-destructive">{detail.last_error}</span> : null}
              </dd>
              <dt className="text-muted-foreground">备注</dt>
              <dd>{detail.note || "—"}</dd>
            </dl>
          )}
          <DialogFooter>
            <Button onClick={() => setDetail(null)}>关闭</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* 编辑 */}
      <Dialog open={!!edit} onOpenChange={(o) => !o && setEdit(null)}>
        <DialogContent className="sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>编辑 WebShell#{edit?.id}</DialogTitle>
            <DialogDescription>任务绑定不可修改；模板留空表示沿用原模板。切换编码必须填写新模板。</DialogDescription>
          </DialogHeader>
          <div className="grid max-h-[70vh] gap-3 overflow-auto pr-1">
            <div className="space-y-1.5">
              <Label>名称</Label>
              <Input value={editForm.name} onChange={(e) => setEditForm({ ...editForm, name: e.target.value })} />
            </div>
            <div className="space-y-1.5">
              <Label>URL</Label>
              <Input
                value={editForm.url}
                onChange={(e) => setEditForm({ ...editForm, url: e.target.value })}
                className="font-mono text-xs"
              />
            </div>
            <div className="grid grid-cols-2 gap-3">
              <div className="space-y-1.5">
                <Label>方法</Label>
                <Select value={editForm.method} onValueChange={(v) => setEditForm({ ...editForm, method: v })}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="POST">POST</SelectItem>
                    <SelectItem value="GET">GET</SelectItem>
                  </SelectContent>
                </Select>
              </div>
              <div className="space-y-1.5">
                <Label>编码</Label>
                <Select value={editForm.encoding} onValueChange={(v) => setEditForm({ ...editForm, encoding: v })}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="raw">raw</SelectItem>
                    <SelectItem value="base64">base64</SelectItem>
                  </SelectContent>
                </Select>
              </div>
            </div>
            <div className="grid grid-cols-2 gap-3">
              <div className="space-y-1.5">
                <Label>主机</Label>
                <Input value={editForm.host} onChange={(e) => setEditForm({ ...editForm, host: e.target.value })} />
              </div>
              <div className="space-y-1.5">
                <Label>类型</Label>
                <Input value={editForm.kind} onChange={(e) => setEditForm({ ...editForm, kind: e.target.value })} placeholder="php / jsp / aspx" />
              </div>
              <div className="space-y-1.5">
                <Label>OS</Label>
                <Input value={editForm.os} onChange={(e) => setEditForm({ ...editForm, os: e.target.value })} />
              </div>
              <div className="space-y-1.5">
                <Label>权限</Label>
                <Input value={editForm.privilege} onChange={(e) => setEditForm({ ...editForm, privilege: e.target.value })} />
              </div>
            </div>
            <div className="space-y-1.5">
              <Label>落地路径</Label>
              <Input value={editForm.path} onChange={(e) => setEditForm({ ...editForm, path: e.target.value })} className="font-mono text-xs" />
            </div>
            <div className="space-y-1.5">
              <Label>备注</Label>
              <Input value={editForm.note} onChange={(e) => setEditForm({ ...editForm, note: e.target.value })} />
            </div>
            <div className="space-y-1.5">
              <Label>请求体模板（留空不修改）</Label>
              <Textarea
                rows={3}
                className="font-mono text-xs"
                value={editForm.body_template}
                onChange={(e) => setEditForm({ ...editForm, body_template: e.target.value })}
                placeholder={editForm.encoding === "base64" ? "cmd={b64}" : "cmd={cmd}"}
              />
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setEdit(null)}>
              取消
            </Button>
            <Button onClick={() => void saveEdit()} disabled={editSaving}>
              {editSaving ? "保存中…" : "保存"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* 执行 */}
      <Dialog open={!!exec} onOpenChange={(o) => !o && setExec(null)}>
        <DialogContent className="sm:max-w-2xl">
          <DialogHeader>
            <DialogTitle>执行命令 · WebShell#{exec?.id}</DialogTitle>
            <DialogDescription>
              <span className="break-all font-mono text-xs">{exec?.url}</span>
              <br />
              任务 #{exec?.task_id} · {exec?.method} · 命令与输出会写审计；不要贴进报告。
            </DialogDescription>
          </DialogHeader>
          <div className="space-y-2">
            <Input value={command} onChange={(e) => setCommand(e.target.value)} placeholder="id / whoami" className="font-mono text-xs" />
            <div className="max-h-[40vh] overflow-auto rounded border bg-muted/30 p-2">
              <pre className="whitespace-pre-wrap text-xs">{output || "（尚无输出）"}</pre>
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setExec(null)}>
              关闭
            </Button>
            <Button onClick={() => void run()} disabled={!command.trim() || running}>
              {running ? "执行中…" : "执行"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* 关联资产 */}
      <Dialog open={!!assetFor} onOpenChange={(o) => !o && setAssetFor(null)}>
        <DialogContent className="sm:max-w-sm">
          <DialogHeader>
            <DialogTitle>关联资产 · WebShell#{assetFor?.id}</DialogTitle>
            <DialogDescription>只能关联已属于该 WebShell 绑定任务的资产；不会新建资产。</DialogDescription>
          </DialogHeader>
          <div className="space-y-1.5">
            <Label>资产 ID</Label>
            <Input value={assetID} onChange={(e) => setAssetID(e.target.value)} placeholder="例如：123" />
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setAssetFor(null)}>
              取消
            </Button>
            <Button onClick={() => void saveAsset()} disabled={assetSaving}>
              {assetSaving ? "关联中…" : "关联"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* 审计 */}
      <Dialog open={!!auditFor} onOpenChange={(o) => !o && setAuditFor(null)}>
        <DialogContent className="sm:max-w-3xl">
          <DialogHeader>
            <DialogTitle>执行审计 · WebShell#{auditFor?.id}</DialogTitle>
            <DialogDescription>每次手工执行与探活都会留痕；请求 URL 已脱敏命令参数。</DialogDescription>
          </DialogHeader>
          <div className="max-h-[60vh] overflow-auto">
            <table className="w-full text-sm">
              <thead className="border-b text-muted-foreground">
                <tr className="text-left">
                  <th className="py-2 pr-3 font-medium">时间</th>
                  <th className="py-2 pr-3 font-medium">操作者</th>
                  <th className="py-2 pr-3 font-medium">命令</th>
                  <th className="py-2 pr-3 font-medium">状态</th>
                  <th className="py-2 pr-3 font-medium">响应预览</th>
                </tr>
              </thead>
              <tbody>
                {audit === null ? (
                  <tr>
                    <td colSpan={5} className="py-8 text-center text-muted-foreground">
                      加载中…
                    </td>
                  </tr>
                ) : audit.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="py-8 text-center text-muted-foreground">
                      暂无记录
                    </td>
                  </tr>
                ) : (
                  audit.map((a) => (
                    <tr key={a.id} className="border-b align-top last:border-0">
                      <td className="py-2 pr-3 text-xs whitespace-nowrap">
                        {a.at ? new Date(a.at).toLocaleString("zh-CN") : "—"}
                      </td>
                      <td className="py-2 pr-3 text-xs">{a.actor || "—"}</td>
                      <td className="max-w-[14rem] py-2 pr-3 font-mono text-xs break-all">{a.command}</td>
                      <td className="py-2 pr-3 text-xs">
                        {a.status || "—"}
                        {a.error ? <span className="ml-1 text-destructive">{a.error}</span> : null}
                      </td>
                      <td className="max-w-[18rem] py-2 pr-3 font-mono text-[10px] break-all text-muted-foreground">
                        {a.response_preview || "—"}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
          <DialogFooter>
            <Button onClick={() => setAuditFor(null)}>关闭</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
