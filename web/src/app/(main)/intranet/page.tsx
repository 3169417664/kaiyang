"use client";

import * as React from "react";

import { ActivityIcon, PlusIcon, RefreshCwIcon, TerminalIcon } from "lucide-react";
import { toast } from "sonner";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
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
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { Textarea } from "@/components/ui/textarea";
import { api } from "@/lib/api";
import type { IntranetCredential, IntranetSession, IntranetSessionCommand, PendingScope, TunnelView } from "@/lib/types";

const statusTone: Record<string, string> = {
  alive: "bg-emerald-500/15 text-emerald-600 dark:text-emerald-400",
  dead: "bg-red-500/15 text-red-600 dark:text-red-400",
  unknown: "bg-amber-500/15 text-amber-600 dark:text-amber-400",
};

export default function IntranetPage() {
  const [sessions, setSessions] = React.useState<IntranetSession[]>([]);
  const [stats, setStats] = React.useState({ alive: 0, dead: 0, unknown: 0 });
  const [loading, setLoading] = React.useState(false);
  const [selected, setSelected] = React.useState<IntranetSession | null>(null);
  const [history, setHistory] = React.useState<IntranetSessionCommand[]>([]);
  const [command, setCommand] = React.useState("id; uname -a");
  const [output, setOutput] = React.useState("");
  const [busy, setBusy] = React.useState(false);
  const [creds, setCreds] = React.useState<IntranetCredential[]>([]);
  const [scopeTask, setScopeTask] = React.useState("");
  const [pendingScopes, setPendingScopes] = React.useState<PendingScope[]>([]);
  const [tunnelTask, setTunnelTask] = React.useState("");
  const [tunnels, setTunnels] = React.useState<TunnelView[]>([]);
  const [tunForm, setTunForm] = React.useState({ via_session_id: "", kind: "socks", adapter: "chisel", target_host: "", target_port: "" });

  const load = React.useCallback(async () => {
    setLoading(true);
    try {
      const r = await api.intranetSessions();
      setSessions(r.sessions ?? []);
      setStats(r.stats ?? { alive: 0, dead: 0, unknown: 0 });
    } catch (e) {
      toast.error((e as Error).message || "加载会话失败");
    } finally {
      setLoading(false);
    }
  }, []);

  React.useEffect(() => { void load(); }, [load]);

  React.useEffect(() => {
    api.intranetCredentials({ limit: 200 })
      .then((r) => setCreds(r.credentials ?? []))
      .catch(() => setCreds([]));
  }, []);

  async function openSession(s: IntranetSession) {
    setSelected(s);
    setOutput("");
    try {
      const r = await api.intranetSession(s.id);
      setHistory(r.commands ?? []);
    } catch {
      setHistory([]);
    }
  }

  async function run() {
    if (!selected || !command.trim()) return;
    setBusy(true);
    try {
      const r = await api.intranetSessionExec(selected.id, command.trim());
      const block = [
        `$ ${command.trim()}`,
        r.stdout || "",
        r.stderr ? `[stderr]\n${r.stderr}` : "",
        r.timed_out ? "[超时]" : "",
        `(${r.duration_ms} ms)`,
      ].filter(Boolean).join("\n");
      setOutput((prev) => (prev ? prev + "\n\n" + block : block));
      void load();
    } catch (e) {
      toast.error((e as Error).message || "执行失败");
    } finally {
      setBusy(false);
    }
  }

  async function probe(s: IntranetSession) {
    try {
      const r = await api.intranetSessionProbe(s.id);
      toast.success(`探活：${r.status || "ok"}`);
      void load();
    } catch (e) {
      toast.error((e as Error).message || "探活失败");
    }
  }

  return (
    <div className="space-y-6 p-4 lg:p-6">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 className="font-semibold text-xl">内网作战 · 会话</h1>
          <p className="mt-1 text-muted-foreground text-sm">
            经授权立足点执行只读/受控命令；所有操作校验任务范围并留痕。
            <span className="ml-2 font-mono text-xs">
              alive {stats.alive} · dead {stats.dead} · unknown {stats.unknown}
            </span>
          </p>
        </div>
        <div className="flex gap-2">
          <CreateSessionDialog onCreated={load} />
          <Button variant="outline" onClick={load} disabled={loading}>
            <RefreshCwIcon className="size-4" /> 刷新
          </Button>
        </div>
      </div>

      <Tabs defaultValue="sessions" className="space-y-4">
        <TabsList>
          <TabsTrigger value="sessions">会话</TabsTrigger>
          <TabsTrigger value="creds">凭据</TabsTrigger>
          <TabsTrigger value="tunnels">隧道</TabsTrigger>
          <TabsTrigger value="pending">待授权</TabsTrigger>
        </TabsList>
        <TabsContent value="tunnels">
          <Card>
            <CardHeader>
              <CardTitle className="text-base">隧道台账</CardTitle>
              <CardDescription>chisel / suo5 多层代理；部署后在跳板侧实测通过才标 alive。</CardDescription>
            </CardHeader>
            <CardContent className="space-y-3">
              <div className="flex flex-wrap gap-2">
                <Input placeholder="任务 ID" value={tunnelTask} onChange={(e) => setTunnelTask(e.target.value)} className="max-w-36" />
                <Button variant="outline" onClick={async () => {
                  if (!tunnelTask) return;
                  try { const r = await api.tunnels(Number(tunnelTask)); setTunnels(r.tunnels ?? []); }
                  catch (e) { toast.error((e as Error).message || "加载失败"); }
                }}>加载</Button>
                <Input placeholder="会话 ID" value={tunForm.via_session_id} onChange={(e) => setTunForm((f) => ({ ...f, via_session_id: e.target.value }))} className="max-w-32" />
                <Input placeholder="kind (socks/portfwd)" value={tunForm.kind} onChange={(e) => setTunForm((f) => ({ ...f, kind: e.target.value }))} className="max-w-40" />
                <Input placeholder="adapter (chisel/suo5)" value={tunForm.adapter} onChange={(e) => setTunForm((f) => ({ ...f, adapter: e.target.value }))} className="max-w-40" />
                <Input placeholder="target_host" value={tunForm.target_host} onChange={(e) => setTunForm((f) => ({ ...f, target_host: e.target.value }))} className="max-w-40" />
                <Input placeholder="target_port" value={tunForm.target_port} onChange={(e) => setTunForm((f) => ({ ...f, target_port: e.target.value }))} className="max-w-28" />
                <Button onClick={async () => {
                  if (!tunnelTask || !tunForm.via_session_id) { toast.error("任务 ID 与会话 ID 必填"); return; }
                  try {
                    await api.tunnelCreate({
                      task_id: Number(tunnelTask), via_session_id: Number(tunForm.via_session_id),
                      kind: tunForm.kind, adapter: tunForm.adapter,
                      target_host: tunForm.target_host, target_port: Number(tunForm.target_port || 0),
                    });
                    toast.success("部署成功");
                    const r = await api.tunnels(Number(tunnelTask)); setTunnels(r.tunnels ?? []);
                  } catch (e) { toast.error((e as Error).message || "部署失败"); }
                }}>部署</Button>
              </div>
              <Table>
                <TableHeader><TableRow><TableHead>ID</TableHead><TableHead>类型</TableHead><TableHead>入口</TableHead><TableHead>目标</TableHead><TableHead>会话</TableHead><TableHead>状态</TableHead><TableHead className="text-right">操作</TableHead></TableRow></TableHeader>
                <TableBody>
                  {tunnels.length === 0 ? <TableRow><TableCell colSpan={7} className="py-6 text-center text-muted-foreground text-sm">暂无隧道</TableCell></TableRow> :
                    tunnels.map((t) => (
                      <TableRow key={t.id}>
                        <TableCell className="font-mono text-xs">{t.id}</TableCell>
                        <TableCell className="font-mono text-xs">{t.adapter}/{t.kind}</TableCell>
                        <TableCell className="font-mono text-xs">{t.entry || `${t.listen_host}:${t.listen_port}`}</TableCell>
                        <TableCell className="font-mono text-xs">{t.target_host ? `${t.target_host}:${t.target_port}` : "—"}</TableCell>
                        <TableCell className="font-mono text-xs">#{t.via_session_id}</TableCell>
                        <TableCell><Badge variant={t.state === "alive" ? "default" : "secondary"}>{t.state}</Badge>{t.error ? <div className="max-w-40 truncate text-[10px] text-red-500" title={t.error}>{t.error}</div> : null}</TableCell>
                        <TableCell className="text-right">
                          <span className="inline-flex gap-1">
                            <Button size="sm" variant="outline" onClick={async () => { try { await api.tunnelProbe(t.id, Number(tunnelTask)); const r = await api.tunnels(Number(tunnelTask)); setTunnels(r.tunnels ?? []); } catch (e) { toast.error((e as Error).message || "探活失败"); } }}>探活</Button>
                            <Button size="sm" variant="outline" onClick={async () => { try { await api.tunnelTeardown(t.id, Number(tunnelTask)); const r = await api.tunnels(Number(tunnelTask)); setTunnels(r.tunnels ?? []); } catch (e) { toast.error((e as Error).message || "拆除失败"); } }}>拆除</Button>
                          </span>
                        </TableCell>
                      </TableRow>
                    ))}
                </TableBody>
              </Table>
            </CardContent>
          </Card>
        </TabsContent>
        <TabsContent value="pending">
          <Card>
            <CardHeader>
              <CardTitle className="text-base">待授权网段</CardTitle>
              <CardDescription>侦察发现 scope 外 IP 时按 /24、/48 聚合；批准后即时写入 task_scope。</CardDescription>
            </CardHeader>
            <CardContent className="space-y-3">
              <div className="flex gap-2">
                <Input placeholder="任务 ID" value={scopeTask} onChange={(e) => setScopeTask(e.target.value)} className="max-w-40" />
                <Button variant="outline" onClick={async () => {
                  if (!scopeTask) return;
                  try {
                    const r = await api.pendingScopes(Number(scopeTask));
                    setPendingScopes(r.items ?? []);
                  } catch (e) { toast.error((e as Error).message || "加载失败"); }
                }}>加载</Button>
                <Button variant="secondary" onClick={async () => {
                  if (!scopeTask) return;
                  try {
                    const r = await api.pendingScopeApproveAll(Number(scopeTask));
                    toast.success(`已批准 ${r.approved ?? 0} 条`);
                    const rr = await api.pendingScopes(Number(scopeTask));
                    setPendingScopes(rr.items ?? []);
                  } catch (e) { toast.error((e as Error).message || "批准失败"); }
                }}>全部批准</Button>
              </div>
              <Table>
                <TableHeader><TableRow><TableHead>网段</TableHead><TableHead>命中</TableHead><TableHead>状态</TableHead><TableHead className="text-right">操作</TableHead></TableRow></TableHeader>
                <TableBody>
                  {pendingScopes.length === 0 ? <TableRow><TableCell colSpan={4} className="py-6 text-center text-muted-foreground text-sm">暂无待授权项</TableCell></TableRow> :
                    pendingScopes.map((p) => (
                      <TableRow key={p.id}>
                        <TableCell className="font-mono text-xs">{p.value}</TableCell>
                        <TableCell className="font-mono text-xs">{p.hits}</TableCell>
                        <TableCell><Badge variant={p.status === "pending" ? "secondary" : "default"}>{p.status}</Badge></TableCell>
                        <TableCell className="text-right">
                          {p.status === "pending" ? (
                            <span className="inline-flex gap-1">
                              <Button size="sm" onClick={async () => { await api.pendingScopeDecide(p.id, "approve"); const r = await api.pendingScopes(Number(scopeTask)); setPendingScopes(r.items ?? []); }}>批准</Button>
                              <Button size="sm" variant="outline" onClick={async () => { await api.pendingScopeDecide(p.id, "dismiss"); const r = await api.pendingScopes(Number(scopeTask)); setPendingScopes(r.items ?? []); }}>忽略</Button>
                            </span>
                          ) : <span className="text-muted-foreground text-xs">已处置</span>}
                        </TableCell>
                      </TableRow>
                    ))}
                </TableBody>
              </Table>
            </CardContent>
          </Card>
        </TabsContent>
        <TabsContent value="creds">
          <Card>
            <CardHeader>
              <CardTitle className="text-base">内网凭据</CardTitle>
              <CardDescription>只读展示 discovered / verified 关系；secret 永不回显。</CardDescription>
            </CardHeader>
            <CardContent>
              <Table>
                <TableHeader><TableRow><TableHead>资产</TableHead><TableHead>账号</TableHead><TableHead>域</TableHead><TableHead>类型</TableHead><TableHead>关系</TableHead><TableHead>目标</TableHead></TableRow></TableHeader>
                <TableBody>
                  {creds.length === 0 ? <TableRow><TableCell colSpan={6} className="py-8 text-center text-muted-foreground text-sm">暂无凭据</TableCell></TableRow> :
                    creds.map((c) => (
                      <TableRow key={`${c.asset_id}-${c.credential_id}`}>
                        <TableCell className="text-xs">{c.asset_name || `#${c.asset_id}`}</TableCell>
                        <TableCell className="font-mono text-xs">{c.username || "—"}</TableCell>
                        <TableCell className="font-mono text-xs">{c.domain || "—"}</TableCell>
                        <TableCell className="font-mono text-xs">{c.cred_type}</TableCell>
                        <TableCell><Badge variant={c.relation === "verified" ? "default" : "secondary"}>{c.relation}</Badge></TableCell>
                        <TableCell className="max-w-[16rem] truncate font-mono text-xs">{c.target}</TableCell>
                      </TableRow>
                    ))}
                </TableBody>
              </Table>
            </CardContent>
          </Card>
        </TabsContent>
        <TabsContent value="sessions">
      <Card>
        <CardHeader>
          <CardTitle className="text-base">会话台账</CardTitle>
          <CardDescription>WebShell 会话的探活、终端与命令历史。</CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead className="w-14">ID</TableHead>
                <TableHead>名称 / 目标</TableHead>
                <TableHead>类型</TableHead>
                <TableHead>任务</TableHead>
                <TableHead>状态</TableHead>
                <TableHead>最近使用</TableHead>
                <TableHead className="text-right">操作</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {sessions.length === 0 ? (
                <TableRow>
                  <TableCell colSpan={7} className="py-10 text-center text-muted-foreground text-sm">
                    {loading ? "加载中…" : "还没有会话。先登记一个授权范围内的 WebShell。"}
                  </TableCell>
                </TableRow>
              ) : sessions.map((s) => (
                <TableRow
                  key={s.id}
                  className={selected?.id === s.id ? "bg-muted/50" : "cursor-pointer"}
                  onClick={() => void openSession(s)}
                >
                  <TableCell className="font-mono text-xs">{s.id}</TableCell>
                  <TableCell className="max-w-[20rem] truncate">
                    <div className="font-medium text-sm">{s.name || s.host || s.url}</div>
                    <div className="truncate font-mono text-[11px] text-muted-foreground">{s.url || s.host}</div>
                  </TableCell>
                  <TableCell className="font-mono text-xs">{s.kind}</TableCell>
                  <TableCell className="font-mono text-xs">#{s.task_id}</TableCell>
                  <TableCell>
                    <Badge className={statusTone[s.status] ?? statusTone.unknown}>{s.status}</Badge>
                    {s.last_error ? (
                      <div className="mt-1 max-w-[12rem] truncate text-[10px] text-red-500" title={s.last_error}>{s.last_error}</div>
                    ) : null}
                  </TableCell>
                  <TableCell className="text-xs text-muted-foreground">{s.last_used_at || "—"}</TableCell>
                  <TableCell className="text-right">
                    <Button size="sm" variant="outline" onClick={(e) => { e.stopPropagation(); void probe(s); }}>
                      <ActivityIcon className="size-3.5" /> 探活
                    </Button>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2 text-base">
            <TerminalIcon className="size-4" /> 会话终端
            {selected ? <span className="font-mono text-muted-foreground text-xs">#{selected.id} {selected.host}</span> : null}
          </CardTitle>
          <CardDescription>命令在目标侧执行（2&gt;&amp;1 合并）；先确认任务范围与授权。</CardDescription>
        </CardHeader>
        <CardContent className="space-y-3">
          {!selected ? (
            <p className="py-6 text-center text-muted-foreground text-sm">从上方选择一个会话。</p>
          ) : (
            <>
              {history.length > 0 ? (
                <pre className="max-h-48 overflow-auto rounded-md border bg-muted/30 p-3 font-mono text-xs">
                  {history.slice(0, 5).reverse().map((c) => `$ ${c.command}\n${c.stdout || ""}`).join("\n\n")}
                </pre>
              ) : null}
              <div className="flex gap-2">
                <Input
                  value={command}
                  onChange={(e) => setCommand(e.target.value)}
                  onKeyDown={(e) => { if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); void run(); } }}
                  placeholder="id; uname -a; ip addr"
                  className="font-mono"
                />
                <Button onClick={run} disabled={busy}>{busy ? "执行中…" : "执行"}</Button>
              </div>
              <pre className="min-h-40 overflow-auto rounded-md bg-slate-950 p-3 font-mono text-xs text-slate-100">{output || "输出会显示在这里。"}</pre>
            </>
          )}
        </CardContent>
      </Card>
        </TabsContent>
      </Tabs>
    </div>
  );
}

function CreateSessionDialog({ onCreated }: { onCreated: () => void }) {
  const [open, setOpen] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  const [form, setForm] = React.useState({
    task_id: "", asset_id: "", name: "", url: "", lang: "php",
    secret: "", method: "POST", cmd_param: "cmd", authorized: false,
  });
  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) =>
    setForm((f) => ({ ...f, [k]: e.target.value }));

  async function submit() {
    if (!form.task_id || !form.asset_id || !form.url.trim()) {
      toast.error("task_id、asset_id、url 必填");
      return;
    }
    if (!form.authorized) {
      toast.error("必须确认目标在书面授权范围内");
      return;
    }
    setBusy(true);
    try {
      await api.intranetSessionCreate({
        task_id: Number(form.task_id),
        asset_id: Number(form.asset_id),
        name: form.name,
        url: form.url.trim(),
        lang: form.lang,
        secret: form.secret,
        method: form.method,
        cmd_param: form.cmd_param,
        authorized: true,
      });
      toast.success("会话已登记并探活");
      setOpen(false);
      onCreated();
    } catch (e) {
      toast.error((e as Error).message || "登记失败");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Dialog open={open} onOpenChange={setOpen}>
      <DialogTrigger asChild>
        <Button><PlusIcon className="size-4" /> 登记会话</Button>
      </DialogTrigger>
      <DialogContent className="max-w-xl">
        <DialogHeader>
          <DialogTitle>登记 WebShell 会话</DialogTitle>
          <DialogDescription>
            仅登记书面授权范围内的主机；密钥/口令存 vault，不回显。task 与 asset 必须属于同一任务范围。
          </DialogDescription>
        </DialogHeader>
        <div className="grid gap-3 md:grid-cols-2">
          <Input placeholder="任务 ID *" value={form.task_id} onChange={set("task_id")} />
          <Input placeholder="资产 ID *" value={form.asset_id} onChange={set("asset_id")} />
          <Input placeholder="名称" value={form.name} onChange={set("name")} />
          <Input placeholder="lang: php / phpcmd / jsp" value={form.lang} onChange={set("lang")} />
          <Input className="md:col-span-2" placeholder="WebShell URL *" value={form.url} onChange={set("url")} />
          <Input placeholder="请求方法" value={form.method} onChange={set("method")} />
          <Input placeholder="命令参数名" value={form.cmd_param} onChange={set("cmd_param")} />
          <Textarea className="md:col-span-2" placeholder="连接密钥/口令（存 vault）" value={form.secret} onChange={set("secret")} />
          <label className="flex items-center gap-2 text-sm md:col-span-2">
            <input
              type="checkbox"
              checked={form.authorized}
              onChange={(e) => setForm((f) => ({ ...f, authorized: e.target.checked }))}
            />
            我确认该主机在书面授权范围内
          </label>
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={() => setOpen(false)}>取消</Button>
          <Button onClick={submit} disabled={busy}>{busy ? "登记中…" : "登记并探活"}</Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
