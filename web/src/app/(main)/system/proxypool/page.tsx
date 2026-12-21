"use client";

import * as React from "react";

import Link from "next/link";

import {
  AlertTriangleIcon,
  CheckCircle2Icon,
  ClipboardPasteIcon,
  DownloadIcon,
  FlaskConicalIcon,
  PlayIcon,
  PlusIcon,
  RefreshCwIcon,
  SaveIcon,
  SquareIcon,
  Trash2Icon,
  WifiIcon,
  XCircleIcon,
} from "lucide-react";
import { toast } from "sonner";

import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { useConfirm } from "@/components/ui/confirm-dialog";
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
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Switch } from "@/components/ui/switch";
import { Textarea } from "@/components/ui/textarea";
import { api } from "@/lib/api";
import { tfNow } from "@/lib/i18n/now";
import { setLocalStorageValue } from "@/lib/local-storage.client";
import { CLASH_SUB_URL_KEY } from "@/lib/proxypool-subscription";
import type {
  LocalProxyCandidate,
  MihomoStatus,
  ProxyPoolEntry,
  ProxyPoolRunning,
  ProxyPoolSubscription,
} from "@/lib/types";

const STRATEGY_LABEL: Record<string, string> = {
  round_robin: tfNow("tasks.i146", "轮询(按权重)"),
  sticky_host: tfNow("tasks.i147", "按目标粘性(同目标固定出口)"),
  sticky_host_random: tfNow("tasks.i148", "按目标粘性(首次随机)"),
  random: tfNow("tasks.i149", "随机"),
};

type CheckRow = {
  index: number;
  url: string;
  ok: boolean;
  latency_ms: number;
  exit_ip?: string;
  error?: string;
  checked_at: string;
};

// 系统 → 代理池:多上游出口配置(轮换/粘性/随机),条目启停与权重。
// 保存即热应用(upstream 钩子按请求选代理);连败 5 次自动熔断 10 分钟,
// 另有主动健康检查定时验证、不通即熔断。
export default function ProxyPoolPage() {
  const confirm = useConfirm();
  const [entries, setEntries] = React.useState<ProxyPoolEntry[]>([]);
  const [strategy, setStrategy] = React.useState("round_robin");
  // 严格出口（默认关，公开版保持旧行为；UI 可开）：池已配置但全部不可用时，
  // 目标请求失败而不是回退直连。
  const [strict, setStrict] = React.useState(false);
  const [running, setRunning] = React.useState<ProxyPoolRunning[]>([]);
  const [capturing, setCapturing] = React.useState(false);
  const [checkTarget, setCheckTarget] = React.useState("");
  const [healthMinutes, setHealthMinutes] = React.useState(10);
  const [lastCheck, setLastCheck] = React.useState<{
    at: string;
    target: string;
    count: number;
    ok_count: number;
    auto?: boolean;
  } | null>(null);
  const [loading, setLoading] = React.useState(true);
  const [saving, setSaving] = React.useState(false);
  const [checking, setChecking] = React.useState(false);
  const [checkRows, setCheckRows] = React.useState<CheckRow[]>([]);
  // 批量操作选择：按下标存，加载/保存/删除后清空（下标会变）。
  const [selected, setSelected] = React.useState<Set<number>>(new Set());
  const [bulkOpen, setBulkOpen] = React.useState(false);
  const [subOpen, setSubOpen] = React.useState(false);
  const [subURL, setSubURL] = React.useState("");
  const [subLoading, setSubLoading] = React.useState(false);
  const [subResult, setSubResult] = React.useState<ProxyPoolSubscription | null>(null);
  // 出口组：Clash MATCH 到哪个 proxy-group（空 = 默认第一个组）。
  const [outbound, setOutbound] = React.useState("");
  const [mihomo, setMihomo] = React.useState<MihomoStatus | null>(null);
  const [mihomoBusy, setMihomoBusy] = React.useState(false);
  // 安装源：官方 GitHub 资产在受限网络常连不上，提供「镜像 URL / 服务器本地文件」两条路。
  const [installSrcOpen, setInstallSrcOpen] = React.useState(false);
  const [installURL, setInstallURL] = React.useState("");
  const [installSHA, setInstallSHA] = React.useState("");
  const [installPath, setInstallPath] = React.useState("");
  const [localBusy, setLocalBusy] = React.useState(false);
  const [localCandidates, setLocalCandidates] = React.useState<LocalProxyCandidate[]>([]);
  const [bulkText, setBulkText] = React.useState("");
  const [bulkMode, setBulkMode] = React.useState<"append" | "replace">("append");
  // 导入前自动验活（默认开）：连不通的行不导入，逐行给出原因。
  const [bulkVerify, setBulkVerify] = React.useState(true);
  const [bulkRejected, setBulkRejected] = React.useState<{ line: number; raw: string; reason: string }[]>([]);
  // 总开关与可用数（0 可用时任务会回退直连/全局代理）。
  const [enabled, setEnabled] = React.useState(true);
  const [usable, setUsable] = React.useState(0);

  const load = React.useCallback(() => {
    setLoading(true);
    api
      .proxyPoolGet()
      .then((r) => {
        setEntries(r.entries ?? []);
        setStrategy(r.strategy || "round_robin");
        setStrict(!!r.strict);
        setEnabled(r.enabled !== false);
        setRunning(r.running ?? []);
        setUsable(r.usable ?? (r.running ?? []).filter((x) => (x.break_remaining ?? 0) === 0).length);
        setCapturing(r.capturing);
        setCheckTarget(r.check_target ?? "");
        setHealthMinutes(r.health_minutes ?? 10);
        setLastCheck(r.last_check ?? null);
        setSelected(new Set());
      })
      .catch((e) => toast.error(tfNow("prox.i081", "加载失败: ") + e))
      .finally(() => setLoading(false));
    api
      .proxyPoolMihomoStatus()
      .then((r) => setMihomo(r.status))
      .catch(() => {
        /* 老版本后端没有 mihomo 接口时静默降级 */
      });
  }, []);

  React.useEffect(load, [load]);

  // 批量导入一段文本（订阅 URI 列表 / 直连节点），并统一提示结果。
  const bulkImportText = async (text: string, note?: string) => {
    const res = await api.proxyPoolBulk({ text, mode: "append", verify: true });
    toast.success(
      tfNow("prox.i082", "订阅导入：新增 {added}、更新 {updated}{note}", {
        added: res.added,
        updated: res.updated,
        note: note ? `；${note}` : "",
      }),
      { duration: 6000 },
    );
    if (res.verify_skipped) toast.warning(res.verify_skipped);
  };

  // 订阅拉取：URI 列表直接导入；Clash YAML 展示「mihomo 启动 / 本机 Clash / 直连节点」三条路。
  const importSubscription = async () => {
    const url = subURL.trim();
    if (!url) {
      toast.error(tfNow("prox.i015", "请填写订阅地址"));
      return;
    }
    setSubLoading(true);
    try {
      const r = await api.proxyPoolSubscriptionFetch(url);
      setSubResult(r);
      setOutbound(r.group_names?.[0] ?? "");
      if (r.format === "clash") {
        // 与「Clash 节点管理」共享地址：那边刷新时会自动重拉，避免用户
        // 在两个页面重复输入，也避免节点页因没有订阅而按钮静默置灰。
        setLocalStorageValue(CLASH_SUB_URL_KEY, url);
        toast.info(
          tfNow(
            "prox.i083",
            "识别到 Clash YAML：{proxies} 个节点，{directNodes} 个可直接用；请选择 mihomo 启动或检测本机 Clash",
            { proxies: r.proxies ?? 0, directNodes: r.direct_nodes ?? 0 },
          ),
          { duration: 8000 },
        );
        return;
      }
      if (!(r.supported?.length ?? 0)) {
        toast.error(r.note || tfNow("prox.i084", "订阅里没有可直接使用的 http/https/socks5 节点"));
        return;
      }
      await bulkImportText(r.text, r.note);
      setSubOpen(false);
      setSubURL("");
      setSubResult(null);
      load();
    } catch (e) {
      toast.error(tfNow("prox.i085", "订阅导入失败: ") + String(e));
    } finally {
      setSubLoading(false);
    }
  };

  // 仅导入 Clash YAML 里 type=http/socks5 的节点（不启动内核）。
  const importDirectNodes = async () => {
    if (!subResult?.text) {
      toast.error(tfNow("prox.i086", "这份 Clash 配置没有可直接导入的 http/socks5 节点"));
      return;
    }
    try {
      await bulkImportText(subResult.text, subResult.note);
      load();
    } catch (e) {
      toast.error(tfNow("prox.i087", "导入直连节点失败: ") + String(e));
    }
  };

  const installMihomo = async () => {
    setMihomoBusy(true);
    try {
      const r = await api.proxyPoolMihomoInstall();
      toast.success(tfNow("prox.i088", "mihomo {version} 已安装", { version: r.install.version }), { duration: 6000 });
      const st = await api.proxyPoolMihomoStatus();
      setMihomo(st.status);
    } catch (e) {
      toast.error(tfNow("prox.i089", "安装 mihomo 失败: ") + String(e), { duration: 10000 });
    } finally {
      setMihomoBusy(false);
    }
  };

  // 从镜像 URL / 服务器本地文件安装。官方 GitHub 资产在受限网络会 60s 超时。
  const installMihomoFrom = async (mode: "url" | "path") => {
    if (mode === "url" && !installSHA.trim()) {
      // 审计 B8：远程 URL 安装必须带 sha256 强校验（后端同样强制）。
      toast.error(
        tfNow(
          "prox.i090",
          "远程 URL 安装必须提供 sha256（先在可信环境取到安装包哈希）；离线场景请改用「从服务器文件安装」",
        ),
        { duration: 10000 },
      );
      return;
    }
    setMihomoBusy(true);
    try {
      const r = await api.proxyPoolMihomoInstall(
        mode === "url" ? { url: installURL.trim(), sha256: installSHA.trim() } : { path: installPath.trim() },
      );
      toast.success(
        tfNow("prox.i034", "mihomo {version}", { version: r.install.version || tfNow("prox.i035", "已安装") }),
        { duration: 6000 },
      );
      const st = await api.proxyPoolMihomoStatus();
      setMihomo(st.status);
    } catch (e) {
      toast.error(tfNow("prox.i089", "安装 mihomo 失败: ") + String(e), { duration: 10000 });
    } finally {
      setMihomoBusy(false);
    }
  };

  const startMihomo = async () => {
    const yaml = subResult?.clash_yaml;
    if (!yaml) {
      toast.error(tfNow("prox.i020", "先拉取 Clash 订阅"));
      return;
    }
    setMihomoBusy(true);
    try {
      const r = await api.proxyPoolMihomoStart({
        yaml,
        use: true,
        outbound: outbound || undefined,
      });
      setMihomo(r.status);
      toast.success(
        tfNow("prox.i091", "mihomo 已启动，mixed-port {port}{lastError}", {
          port: r.status.port,
          lastError: r.status.last_error ? `；${r.status.last_error}` : "",
        }),
        { duration: 8000 },
      );
      load();
    } catch (e) {
      toast.error(tfNow("prox.i092", "mihomo 启动失败: ") + String(e), { duration: 10000 });
    } finally {
      setMihomoBusy(false);
    }
  };

  const stopMihomo = async () => {
    setMihomoBusy(true);
    try {
      await api.proxyPoolMihomoStop();
      toast.success(tfNow("prox.i093", "mihomo 已停止，对应池条目已移除"));
      const st = await api.proxyPoolMihomoStatus();
      setMihomo(st.status);
      load();
    } catch (e) {
      toast.error(tfNow("prox.i094", "停止 mihomo 失败: ") + String(e));
    } finally {
      setMihomoBusy(false);
    }
  };

  const detectLocal = async (use = true, ports?: number[]) => {
    setLocalBusy(true);
    try {
      const r = await api.proxyPoolDetectLocal({ ports, use });
      const cands = r.candidates ?? [];
      setLocalCandidates(cands);
      const ok = cands.filter((c) => c.ok).length;
      const listening = cands.filter((c) => c.listening).length;
      if (ok === 0) {
        if (listening > 0) {
          toast.warning(
            tfNow("prox.i095", "{listening} 个端口在监听，但经它们出网失败；出口节点或规则可能不可用，详情见检测结果", {
              listening: listening,
            }),
            { duration: 10000 },
          );
        } else {
          toast.warning(
            tfNow(
              "prox.i096",
              "没有发现正在监听的本地 Clash 端口（已探测 {length} 个）；若 Clash 使用自定义端口，请启动平台 mihomo 或填写端口设置",
              { length: cands.length },
            ),
            { duration: 10000 },
          );
        }
      } else {
        toast.success(
          tfNow("prox.i097", "发现 {ok} 个可用本机端口{added}", {
            ok: ok,
            added: use ? tfNow("prox.i098", "，已加入 {added} 条", { added: r.added }) : "",
          }),
        );
      }
      if (use) load();
    } catch (e) {
      toast.error(tfNow("prox.i099", "检测本机代理失败: ") + String(e));
    } finally {
      setLocalBusy(false);
    }
  };

  const save = async () => {
    // 空列表保存 = 清空整池：必须人工确认（页面状态过期时也不能静默清掉）。
    let confirmClear = false;
    if (entries.length === 0) {
      const ok = await confirm({
        title: tfNow("prox.i100", "清空代理池？"),
        description: tfNow(
          "prox.i101",
          "当前列表为空，保存会清空代理池里的全部条目。如果你只是没看到已有条目，先刷新页面再操作。",
        ),
        confirmText: tfNow("prox.i102", "清空并保存"),
        destructive: true,
      });
      if (!ok) return;
      confirmClear = true;
    }
    setSaving(true);
    try {
      await api.proxyPoolPut({ entries, strategy, enabled, strict, confirm_clear: confirmClear });
      toast.success(tfNow("prox.i103", "代理池已保存并热应用"));
      load();
    } catch (e) {
      toast.error(tfNow("prox.i104", "保存失败: ") + e);
    } finally {
      setSaving(false);
    }
  };

  // 严格出口：立即热应用。开启后池全部熔断时请求失败而不是直连。
  const toggleStrict = async (v: boolean) => {
    setStrict(v);
    try {
      await api.proxyPoolPut({ entries, strategy, enabled, strict: v });
      toast.success(
        v
          ? tfNow("prox.i105", "严格出口已开启：代理不可用时请求失败，不会回退直连")
          : tfNow("prox.i106", "严格出口已关闭：代理不可用时会回退全局代理/直连"),
      );
      load();
    } catch (e) {
      setStrict(!v);
      toast.error(tfNow("prox.i107", "切换失败: ") + e);
    }
  };

  // 总开关：立即热应用（不需要点保存）。
  const toggleEnabled = async (v: boolean) => {
    setEnabled(v);
    try {
      await api.proxyPoolPut({ entries, strategy, enabled: v, strict });
      toast.success(
        v
          ? tfNow("prox.i108", "代理池已启用 · 新请求开始走池内出口")
          : tfNow("prox.i109", "代理池已停用 · 回退全局代理/直连"),
      );
      load();
    } catch (e) {
      setEnabled(!v);
      toast.error(tfNow("prox.i107", "切换失败: ") + e);
    }
  };

  const update = (i: number, patch: Partial<ProxyPoolEntry>) => {
    setEntries((prev) => prev.map((e, j) => (j === i ? { ...e, ...patch } : e)));
  };

  const failuresByURL = React.useMemo(() => {
    const m: Record<string, ProxyPoolRunning> = {};
    for (const r of running) m[r.url] = r;
    return m;
  }, [running]);

  // 失效 = 熔断中（被动连败或主动健康检查判定不通）。
  const deadURLs = React.useMemo(
    () => new Set(running.filter((r) => (r.break_remaining ?? 0) > 0).map((r) => r.url)),
    [running],
  );

  const runCheck = async (urls?: string[]) => {
    setChecking(true);
    try {
      const res = await api.proxyPoolCheck({
        urls,
        target: checkTarget || undefined,
        break_on_fail: true,
      });
      setCheckRows(res.results ?? []);
      const ok = (res.results ?? []).filter((r) => r.ok).length;
      const total = (res.results ?? []).length;
      if (total === 0) {
        toast.warning(tfNow("prox.i110", "没有可验证的条目（池为空或已全部停用）"));
      } else {
        toast.success(tfNow("prox.i111", "验证完成：{ok}/{total} 可用，不通的已熔断", { ok: ok, total: total }));
      }
      load();
    } catch (e) {
      toast.error(tfNow("prox.i112", "验证失败: ") + e);
    } finally {
      setChecking(false);
    }
  };

  const doBulk = async () => {
    try {
      const res = await api.proxyPoolBulk({
        text: bulkText,
        mode: bulkMode,
        verify: bulkVerify,
      });
      const bad = res.invalid?.length ?? 0;
      const rejected = res.rejected ?? [];
      setBulkRejected(rejected);
      const parts = [
        tfNow("prox.i113", "新增 {added}", { added: res.added }),
        tfNow("prox.i114", "更新 {updated}", { updated: res.updated }),
      ];
      if (bad) parts.push(tfNow("prox.i115", "{bad} 行无效", { bad: bad }));
      if (rejected.length)
        parts.push(tfNow("prox.i116", "{length} 个连不通（新增已丢弃/原有已停用）", { length: rejected.length }));
      if (res.verify_skipped) parts.push(tfNow("prox.i117", "验活已跳过"));
      toast.success(tfNow("prox.i118", "导入完成：{join}", { join: parts.join("、") }));
      if (res.verify_skipped) toast.warning(res.verify_skipped);
      setBulkOpen(rejected.length > 0 || bad > 0);
      if (rejected.length === 0 && bad === 0) {
        setBulkText("");
        setBulkOpen(false);
      }
      load();
    } catch (e) {
      toast.error(tfNow("prox.i119", "导入失败: ") + e);
    }
  };

  // 最近一次验证判失败的条目（按后端返回的全量下标映射回 entries）。
  const failedIndexes = React.useMemo(() => {
    const s = new Set<number>();
    for (const r of checkRows) {
      if (!r.ok && r.index >= 0 && r.index < entries.length) s.add(r.index);
    }
    return s;
  }, [checkRows, entries.length]);

  const deadIndexes = React.useMemo(() => {
    const s = new Set<number>();
    entries.forEach((e, i) => {
      if (deadURLs.has(e.url)) s.add(i);
    });
    return s;
  }, [entries, deadURLs]);

  const toggleSelect = (i: number) => {
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(i)) next.delete(i);
      else next.add(i);
      return next;
    });
  };

  const selectedURLs = React.useMemo(
    () => [...selected].map((i) => entries[i]?.url).filter((u): u is string => Boolean(u)),
    [selected, entries],
  );

  const removeSelected = () => {
    if (selected.size === 0) {
      toast.info(tfNow("prox.i120", "先勾选要删除的条目"));
      return;
    }
    setEntries((prev) => prev.filter((_, i) => !selected.has(i)));
    toast.success(tfNow("prox.i121", "已移除 {size} 个条目，点「保存并热应用」生效", { size: selected.size }));
    setSelected(new Set());
    setCheckRows([]);
  };

  const removeDead = () => {
    const doomed = new Set<number>([...deadIndexes, ...failedIndexes]);
    if (doomed.size === 0) {
      toast.info(tfNow("prox.i122", "没有失效条目（先「一键检测」拿到验证结果，或等熔断状态）"));
      return;
    }
    setEntries((prev) => prev.filter((_, i) => !doomed.has(i)));
    toast.success(tfNow("prox.i123", "已移除 {size} 个失效条目，点「保存并热应用」生效", { size: doomed.size }));
    setSelected(new Set());
    setCheckRows([]);
  };

  const localOK = localCandidates.filter((c) => c.ok).length;
  const localListening = localCandidates.filter((c) => c.listening).length;

  return (
    <div className="flex h-full flex-col gap-4 overflow-y-auto p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex min-w-0 flex-wrap items-center gap-2">
          <h1 className="text-lg font-semibold">{tfNow("shell.egress.source.pool", "代理池")}</h1>
          <div className="flex items-center gap-1.5">
            <Switch
              checked={enabled}
              onCheckedChange={toggleEnabled}
              disabled={loading}
              aria-label={tfNow("prox.i124", "启用代理池")}
            />
            <span className="text-xs text-muted-foreground">
              {enabled ? tfNow("icept.i057", "已启用") : tfNow("traffic.disabled", "已停用")}
            </span>
          </div>
          <Badge variant={enabled && entries.length > 0 ? "default" : "secondary"}>
            {!enabled
              ? tfNow("prox.i125", "已停用 · {length} 条已保存", { length: entries.length })
              : entries.length === 0
                ? tfNow("prox.i126", "空池(直连/全局代理)")
                : tfNow("prox.i127", "{usable}/{length} 可用", { usable: usable, length: entries.length })}
          </Badge>
          {deadURLs.size > 0 && <Badge variant="destructive">{deadURLs.size} {tfNow("prox.i196", "个不可用")}</Badge>}
          {mihomo && (
            <Badge
              variant={mihomo.running ? "default" : "secondary"}
              title={mihomo.last_error || mihomo.binary || tfNow("prox.i128", "mihomo 未安装")}
            >
              mihomo{" "}
              {mihomo.running
                ? `:${mihomo.port}`
                : mihomo.installed
                  ? tfNow("prox.i035", "已安装")
                  : tfNow("prox.i040", "未安装")}
            </Badge>
          )}
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <Button variant="outline" size="sm" onClick={() => void detectLocal(true)} disabled={localBusy}>
            <WifiIcon className="mr-1 size-4" />
            {localBusy ? tfNow("sync.i013", "检测中…") : tfNow("prox.i129", "检测本机代理")}
          </Button>
          {mihomo?.running && (
            <Button variant="outline" size="sm" onClick={() => void stopMihomo()} disabled={mihomoBusy}>
              <SquareIcon className="mr-1 size-4" />
              {tfNow("prox.i197", "停止 mihomo")}
            </Button>
          )}
          <Dialog open={subOpen} onOpenChange={setSubOpen}>
            <DialogTrigger asChild>
              <Button variant="outline" size="sm">
                <RefreshCwIcon className="mr-1 size-4" />
                {tfNow("prox.i198", "订阅导入")}
              </Button>
            </DialogTrigger>
            <DialogContent className="max-h-[85vh] overflow-y-auto sm:max-w-xl">
              <DialogHeader>
                <DialogTitle>{tfNow("prox.i130", "从订阅导入")}</DialogTitle>
                <DialogDescription>
                  {tfNow("prox.i199", "支持 URI 列表和 Clash/mihomo YAML。YAML 里 http/socks5 节点可直接入池； vmess/ss/trojan/vless用「mihomo 启动并接入」或复用本机 Clash 端口。 订阅地址会做私网/回环校验（防 SSRF）。")}
                </DialogDescription>
              </DialogHeader>
              <div className="space-y-2">
                <Label>{tfNow("prox.i131", "订阅地址")}</Label>
                <Input
                  value={subURL}
                  onChange={(e) => setSubURL(e.target.value)}
                  placeholder="https://example.com/api/v1/client/subscribe?token=..."
                  className="font-mono text-xs"
                />
              </div>
              {subResult && (
                <div className="space-y-2 rounded-md border p-3 text-xs">
                  <div className="flex flex-wrap items-center gap-1.5">
                    <Badge variant={subResult.format === "clash" ? "default" : "secondary"}>
                      {subResult.format === "clash" ? "Clash YAML" : tfNow("prox.i132", "URI 列表")}
                    </Badge>
                    {typeof subResult.proxies === "number" && (
                      <Badge variant="secondary">{tfNow("prox.i070", "节点")} {subResult.proxies}</Badge>
                    )}
                    <Badge variant="secondary">
                      {tfNow("prox.i200", "可直接用")} {subResult.direct_nodes ?? subResult.supported?.length ?? 0}
                    </Badge>
                    {subResult.unsupported > 0 && <Badge variant="secondary">{tfNow("prox.i201", "需内核")} {subResult.unsupported}</Badge>}
                    {subResult.invalid > 0 && <Badge variant="destructive">{tfNow("prox.i202", "无效")} {subResult.invalid}</Badge>}
                    {(subResult.ignored ?? 0) > 0 && <Badge variant="outline">{tfNow("prox.i179", "忽略信息")} {subResult.ignored}</Badge>}
                  </div>
                  {subResult.note && <p className="break-words text-muted-foreground">{subResult.note}</p>}
                  {!!subResult.local_ports?.length && (
                    <p>
                      {tfNow("prox.i203", "YAML 自带端口：")}
                      <span className="ml-1 font-mono">{subResult.local_ports.join(", ")}</span>
                    </p>
                  )}
                  {subResult.format === "clash" && !!subResult.group_names?.length && (
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="text-muted-foreground">{tfNow("prox.i133", "出口组")}</span>
                      <Select value={outbound || subResult.group_names[0]} onValueChange={setOutbound}>
                        <SelectTrigger className="h-7 w-48 text-xs">
                          <SelectValue />
                        </SelectTrigger>
                        <SelectContent>
                          {subResult.group_names.map((g) => (
                            <SelectItem key={g} value={g}>
                              {g}
                            </SelectItem>
                          ))}
                        </SelectContent>
                      </Select>
                      <span className="text-[11px] text-muted-foreground">
                        {tfNow("prox.i172", "启动后规则为 MATCH,<出口组>")}
                      </span>
                    </div>
                  )}
                  {subResult.format === "clash" && (
                    <div className="flex flex-wrap gap-2 pt-1">
                      <Button size="sm" onClick={() => void startMihomo()} disabled={mihomoBusy}>
                        <PlayIcon className="mr-1 size-4" />
                        {tfNow("prox.i204", "mihomo 启动并接入")}
                      </Button>
                      <Button size="sm" variant="outline" onClick={() => void installMihomo()} disabled={mihomoBusy}>
                        <DownloadIcon className="mr-1 size-4" />
                        {tfNow("prox.i176", "安装 mihomo")}
                      </Button>
                      <Button
                        size="sm"
                        variant="outline"
                        onClick={() => void detectLocal(true, subResult.local_ports)}
                        disabled={localBusy}
                      >
                        <WifiIcon className="mr-1 size-4" />
                        {tfNow("prox.i205", "用本机 Clash 端口")}
                      </Button>
                      {(subResult.direct_nodes ?? 0) > 0 && (
                        <Button size="sm" variant="outline" onClick={() => void importDirectNodes()}>
                          <PlusIcon className="mr-1 size-4" />
                          {tfNow("prox.i206", "仅导入直连节点")}
                        </Button>
                      )}
                    </div>
                  )}
                  {subResult.format === "clash" && (
                    <div className="space-y-2 pt-1">
                      <p className="text-[11px] text-muted-foreground">
                        {tfNow("prox.i207", "「安装 mihomo」优先走加速镜像（校验 GitHub 官方SHA-256），失败自动回退官方源；也可用下方安装源。")}
                      </p>
                      <Button
                        size="sm"
                        variant="ghost"
                        className="h-7 px-2 text-xs"
                        onClick={() => setInstallSrcOpen((v) => !v)}
                      >
                        {installSrcOpen
                          ? tfNow("prox.i134", "收起安装源")
                          : tfNow("prox.i135", "GitHub 连不上？换安装源（镜像 / 离线）")}
                      </Button>
                      {installSrcOpen && (
                        <div className="space-y-2 rounded border p-2">
                          <p className="break-words text-muted-foreground">
                            {tfNow("prox.i208", "官方 GitHub 资产在受限网络会超时。可填内网镜像地址（.gz/.zip/裸二进制），或先把安装包拷到服务器再按本地文件安装。")}
                          </p>
                          <Input
                            value={installURL}
                            onChange={(e) => setInstallURL(e.target.value)}
                            placeholder={tfNow("prox.i136", "https://内网镜像/mihomo-linux-amd64-vX.Y.Z.gz")}
                            className="h-8 font-mono text-[11px]"
                          />
                          <Input
                            value={installSHA}
                            onChange={(e) => setInstallSHA(e.target.value)}
                            placeholder={tfNow("prox.i137", "sha256（URL 安装必填，64 位十六进制）")}
                            className="h-8 font-mono text-[11px]"
                          />
                          <Button
                            size="sm"
                            variant="outline"
                            onClick={() => void installMihomoFrom("url")}
                            disabled={mihomoBusy || !installURL.trim()}
                          >
                            {tfNow("prox.i209", "从 URL 安装")}
                          </Button>
                          <div className="border-t pt-2">
                            <Input
                              value={installPath}
                              onChange={(e) => setInstallPath(e.target.value)}
                              placeholder={tfNow("prox.i138", "服务器本地路径，如 /tmp/mihomo-linux-amd64-vX.Y.Z.gz")}
                              className="h-8 font-mono text-[11px]"
                            />
                            <Button
                              size="sm"
                              variant="outline"
                              className="mt-2"
                              onClick={() => void installMihomoFrom("path")}
                              disabled={mihomoBusy || !installPath.trim()}
                            >
                              {tfNow("prox.i210", "从服务器文件安装")}
                            </Button>
                          </div>
                        </div>
                      )}
                    </div>
                  )}
                  {localCandidates.length > 0 && (
                    <div className="max-h-32 overflow-y-auto rounded border p-2 font-mono text-[11px]">
                      {localCandidates.map((c) => (
                        <div key={c.url} className={c.ok ? "text-emerald-600" : "text-muted-foreground"}>
                          {c.ok ? "✓" : "×"} {c.url}
                          {c.ok
                            ? ` · ${c.latency_ms}ms${c.exit_ip ? ` · ${c.exit_ip}` : ""}`
                            : tfNow("prox.i139", " · {error}", { error: c.error ?? tfNow("he.i048", "不可用") })}
                        </div>
                      ))}
                    </div>
                  )}
                </div>
              )}
              <DialogFooter>
                <Button variant="outline" onClick={() => setSubOpen(false)}>
                  {tfNow("common.cancel", "取消")}
                </Button>
                <Button onClick={() => void importSubscription()} disabled={subLoading}>
                  {subLoading ? tfNow("prox.i045", "拉取中…") : tfNow("prox.i047", "拉取订阅")}
                </Button>
              </DialogFooter>
            </DialogContent>
          </Dialog>
          <Dialog open={bulkOpen} onOpenChange={setBulkOpen}>
            <DialogTrigger asChild>
              <Button variant="outline" size="sm">
                <ClipboardPasteIcon className="mr-1 size-4" />
                {tfNow("prox.i211", "批量导入")}
              </Button>
            </DialogTrigger>
            <DialogContent className="sm:max-w-2xl">
              <DialogHeader>
                <DialogTitle>{tfNow("prox.i140", "批量导入代理")}</DialogTitle>
                <DialogDescription>
                  {tfNow("prox.i212", "一行一个。自动识别")} <code>1.2.3.4:8080</code>、<code>http://…</code>、<code>socks5://user:pass@…</code>
                  、<code>1.2.3.4:8080:user:pass</code>；<code>#</code> {tfNow("prox.i213", "开头是注释；")}
                  <code>{tfNow("prox.i141", "名字 | 地址")}</code> {tfNow("prox.i214", "可指定名称。省略协议按 http 处理。")}
                </DialogDescription>
              </DialogHeader>
              <Textarea
                value={bulkText}
                onChange={(e) => setBulkText(e.target.value)}
                rows={12}
                className="font-mono text-xs"
                placeholder={tfNow(
                  "prox.i142",
                  "# 名称 | 地址\nHK-01 | 1.2.3.4:8080\nsocks5://user:pass@5.6.7.8:1080\n10.0.0.1:3128:user:pass",
                )}
              />
              <div className="flex flex-wrap items-center gap-4">
                <div className="flex items-center gap-3">
                  <Label className="text-xs">{tfNow("prox.i143", "导入方式")}</Label>
                  <Select value={bulkMode} onValueChange={(v) => setBulkMode(v as "append" | "replace")}>
                    <SelectTrigger className="w-40">
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      <SelectItem value="append">{tfNow("prox.i144", "追加到现有列表")}</SelectItem>
                      <SelectItem value="replace">{tfNow("prox.i145", "替换整个列表")}</SelectItem>
                    </SelectContent>
                  </Select>
                </div>
                <div className="flex items-center gap-2">
                  <Switch id="bulk-verify" checked={bulkVerify} onCheckedChange={setBulkVerify} />
                  <Label htmlFor="bulk-verify" className="text-xs font-normal">
                    {tfNow("prox.i215", "导入前验证连通（不通的不导入）")}
                  </Label>
                </div>
              </div>
              {bulkRejected.length > 0 && (
                <div className="max-h-40 overflow-y-auto rounded-md border p-2 text-xs">
                  <p className="mb-1 font-medium text-destructive">{tfNow("prox.i216", "以下")} {bulkRejected.length} {tfNow("prox.i217", "个连不通，已丢弃：")}</p>
                  <ul className="space-y-0.5 font-mono">
                    {bulkRejected.slice(0, 50).map((r) => (
                      <li key={`${r.line}-${r.raw}`} className="truncate text-muted-foreground">
                        {tfNow("shell.i287", "第 {n} 行", { n: r.line })} {r.raw} — {r.reason}
                      </li>
                    ))}
                  </ul>
                </div>
              )}
              <DialogFooter>
                <Button variant="outline" size="sm" onClick={() => setBulkOpen(false)}>
                  {tfNow("common.cancel", "取消")}
                </Button>
                <Button size="sm" onClick={doBulk} disabled={!bulkText.trim()}>
                  {tfNow("settings.i071", "导入")}
                </Button>
              </DialogFooter>
            </DialogContent>
          </Dialog>

          <Button variant="outline" size="sm" onClick={load} disabled={loading}>
            <RefreshCwIcon className={"mr-1 size-4" + (loading ? " animate-spin" : "")} />
            {tfNow("common.refresh", "刷新")}
          </Button>
          <Button size="sm" onClick={save} disabled={saving}>
            <SaveIcon className="mr-1 size-4" />
            {tfNow("prox.i219", "保存并热应用")}
          </Button>
        </div>
      </div>

      {localCandidates.length > 0 && (
        <Alert variant={localOK > 0 ? "default" : "destructive"}>
          <AlertTitle>{tfNow("prox.i146", "本机代理检测结果")}</AlertTitle>
          <AlertDescription>
            <p>
              {localOK > 0
                ? tfNow("prox.i147", "发现 {localok} 个可用端口{localok2}。", {
                    localok: localOK,
                    localok2:
                      localListening > localOK
                        ? tfNow("prox.i148", "；另有 {localok} 个端口在监听但出网失败", {
                            localok: localListening - localOK,
                          })
                        : "",
                  })
                : localListening > 0
                  ? tfNow(
                      "prox.i149",
                      "有 {locallistening} 个端口在监听，但经它们出网失败：请检查出口节点/规则，而不是重启 Clash。",
                      { locallistening: localListening },
                    )
                  : tfNow(
                      "prox.i150",
                      "没有端口在监听（共探测 {length} 个）。如果 Clash 使用自定义端口，请启动平台 mihomo，或把端口写入设置。",
                      { length: localCandidates.length },
                    )}
            </p>
            <div className="mt-2 max-h-32 overflow-y-auto rounded border p-2 font-mono text-[11px]">
              {localCandidates.map((c) => (
                <div key={c.url} className={c.ok ? "text-emerald-600" : "text-muted-foreground"}>
                  {c.ok ? "✓" : c.listening ? "!" : "×"} {c.url}
                  {c.source === "mihomo-managed" ? tfNow("prox.i151", " · 平台内核") : ""}
                  {c.ok
                    ? ` · ${c.latency_ms}ms${c.exit_ip ? ` · ${c.exit_ip}` : ""}`
                    : tfNow("prox.i152", " · {listening}", {
                        listening:
                          c.error ?? (c.listening ? tfNow("prox.i153", "出网失败") : tfNow("he.i048", "不可用")),
                      })}
                </div>
              ))}
            </div>
            <Button variant="ghost" size="sm" className="mt-1" onClick={() => setLocalCandidates([])}>
              {tfNow("common.collapse", "收起")}
            </Button>
          </AlertDescription>
        </Alert>
      )}

      <p className="text-xs text-muted-foreground">
        {!enabled
          ? tfNow("prox.i154", "代理池已停用：Agent 流量回退全局出口代理或直连。")
          : capturing
            ? tfNow("prox.i155", "代理池已启用：Agent 流量经记录代理按策略轮换出口，并全量留痕。")
            : tfNow(
                "prox.i156",
                "代理池已启用：流量捕获关闭时直接注入 Bash/WebFetch 的 HTTP_PROXY；每个 worker 启动时固定一个出口（无流量留痕）。",
              )}
      </p>
      {enabled && entries.length > 0 && usable === 0 && (
        <p className="text-sm text-destructive">
          {strict
            ? tfNow(
                "prox.i157",
                "当前 0 个可用出口：严格出口已开启，目标请求会直接失败（不会回退直连）。请重新验证或更换代理。",
              )
            : tfNow(
                "prox.i158",
                "当前 0 个可用出口：任务会回退直连/全局代理（真实 IP 会暴露）。请重新验证或更换代理后再启用。",
              )}
        </p>
      )}

      <Card>
        <CardHeader className="pb-2">
          <CardTitle className="text-sm font-medium">{tfNow("prox.i159", "轮换策略")}</CardTitle>
        </CardHeader>
        <CardContent className="flex flex-wrap items-center gap-3">
          <Select value={strategy} onValueChange={setStrategy}>
            <SelectTrigger className="w-72">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="round_robin">{tfNow("tasks.i146", "轮询(按权重)")}</SelectItem>
              <SelectItem value="sticky_host">{tfNow("tasks.i147", "按目标粘性(同目标固定出口)")}</SelectItem>
              <SelectItem value="sticky_host_random">{tfNow("prox.i160", "按目标粘性(首次随机选定)")}</SelectItem>
              <SelectItem value="random">{tfNow("tasks.i149", "随机")}</SelectItem>
            </SelectContent>
          </Select>
          <p className="text-xs text-muted-foreground">
            {tfNow("prox.i220", "连败 5 次自动熔断 10 分钟;池非空时优先于「全局出口代理」。 「首次随机」=同一目标第一次随机选一个出口并固定，该出口挂掉后自动换。")}
          </p>
          <label className="flex w-full items-center gap-2 text-xs">
            <input
              type="checkbox"
              className="size-4"
              checked={strict}
              onChange={(e) => void toggleStrict(e.target.checked)}
            />
            {tfNow("prox.i221", "严格出口：代理已配置但不可用时，目标请求失败而不是回退直连（防止真实 IP 暴露）")}
          </label>
        </CardContent>
      </Card>

      <Card>
        <CardHeader className="pb-2">
          <CardTitle className="text-sm font-medium">{tfNow("prox.i161", "健康检查与验证")}</CardTitle>
        </CardHeader>
        <CardContent className="space-y-3">
          <div className="flex flex-wrap items-end gap-3">
            <div className="grid gap-1.5">
              <Label htmlFor="check-target" className="text-xs">
                {tfNow("prox.i222", "探测地址")}
              </Label>
              <Input
                id="check-target"
                className="w-72"
                value={checkTarget}
                onChange={(e) => setCheckTarget(e.target.value)}
                placeholder="https://api.ipify.org?format=json"
              />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="health-min" className="text-xs">
                {tfNow("prox.i223", "自动检查间隔（分钟，0=关闭）")}
              </Label>
              <Input
                id="health-min"
                type="number"
                min={0}
                className="w-32"
                value={healthMinutes}
                onChange={(e) => setHealthMinutes(Math.max(0, Number(e.target.value) || 0))}
              />
            </div>
            <Button variant="outline" size="sm" onClick={() => runCheck()} disabled={checking}>
              <FlaskConicalIcon className={"mr-1 size-4" + (checking ? " animate-pulse" : "")} />
              {tfNow("prox.i224", "验证全部")}
            </Button>
            {deadURLs.size > 0 && (
              <Button variant="outline" size="sm" onClick={removeDead}>
                <Trash2Icon className="mr-1 size-4" />
                {tfNow("prox.i225", "移除失效条目")}
              </Button>
            )}
          </div>
          {lastCheck && (
            <p className="text-xs text-muted-foreground">
              {tfNow("prox.i226", "最近检查：")}{new Date(lastCheck.at).toLocaleString()} · {lastCheck.ok_count}/{lastCheck.count} {tfNow("he.available", "可用")}
              {lastCheck.auto ? tfNow("prox.i162", "（自动巡检）") : ""} {tfNow("prox.i227", "· 探测")} {lastCheck.target}
            </p>
          )}
          {checkRows.length > 0 && (
            <div className="overflow-x-hidden rounded-md border">
              <table className="w-full table-fixed text-sm">
                <thead>
                  <tr className="border-b text-left text-muted-foreground">
                    <th className="py-2 pr-4 font-medium">{tfNow("tasks.i192", "出口")}</th>
                    <th className="py-2 pr-4 font-medium">{tfNow("prox.i163", "结果")}</th>
                    <th className="py-2 pr-4 font-medium">{tfNow("prox.i164", "耗时")}</th>
                    <th className="py-2 pr-4 font-medium">{tfNow("prox.i165", "出口 IP")}</th>
                    <th className="py-2 pr-4 font-medium">{tfNow("ntf.i052", "错误")}</th>
                  </tr>
                </thead>
                <tbody>
                  {checkRows.map((r) => (
                    <tr key={r.index} className="border-b last:border-0">
                      <td className="py-2 pr-4 font-mono text-xs">{r.url}</td>
                      <td className="py-2 pr-4">
                        {r.ok ? (
                          <span className="inline-flex items-center gap-1 text-emerald-600 dark:text-emerald-400">
                            <CheckCircle2Icon className="size-4" /> {tfNow("he.available", "可用")}
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1 text-destructive">
                            <XCircleIcon className="size-4" /> {tfNow("he.i048", "不可用")}
                          </span>
                        )}
                      </td>
                      <td className="py-2 pr-4 tabular-nums">{r.latency_ms} ms</td>
                      <td className="py-2 pr-4 font-mono text-xs">{r.exit_ip ?? "—"}</td>
                      <td className="py-2 pr-4 text-destructive text-xs">{r.error ?? "—"}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </CardContent>
      </Card>

      <Card>
        <CardHeader className="pb-2 flex-row flex items-center justify-between space-y-0">
          <CardTitle className="text-sm font-medium">{tfNow("prox.i166", "上游代理")}</CardTitle>
          <div className="flex flex-wrap items-center gap-2">
            <Link href="/system/proxypool/clash">
              <Button variant="secondary" size="sm">
                <WifiIcon className="mr-1 size-4" />
                {tfNow("prox.i037", "Clash 节点管理")}
              </Button>
            </Link>
            <Button
              variant="outline"
              size="sm"
              onClick={() => setEntries((p) => [...p, { url: "", name: "", enabled: true, weight: 1 }])}
            >
              <PlusIcon className="mr-1 size-4" />
              {tfNow("ntf.i102", "添加")}
            </Button>
          </div>
        </CardHeader>
        <CardContent className="space-y-2">
          {entries.length > 0 && (
            <div className="flex flex-wrap items-center gap-2 rounded-md border bg-muted/30 px-2 py-1.5 text-xs">
              <span className="text-muted-foreground">{tfNow("prox.i167", "批量：")}</span>
              <Button
                variant="ghost"
                size="sm"
                className="h-7 px-2"
                onClick={() => setSelected(new Set(entries.map((_, i) => i)))}
              >
                {tfNow("common.selectAll", "全选")}
              </Button>
              <Button
                variant="ghost"
                size="sm"
                className="h-7 px-2"
                onClick={() =>
                  setSelected((prev) => {
                    const next = new Set<number>();
                    entries.forEach((_, i) => {
                      if (!prev.has(i)) next.add(i);
                    });
                    return next;
                  })
                }
              >
                {tfNow("prox.i180", "反选")}
              </Button>
              <Button
                variant="ghost"
                size="sm"
                className="h-7 px-2"
                disabled={selected.size === 0}
                onClick={() => setSelected(new Set())}
              >
                {tfNow("traffic.i001", "清空")}
              </Button>
              <span className="tabular-nums text-muted-foreground">{tfNow("findings.i108", "已选")} {selected.size}</span>
              <span className="mx-1 h-4 w-px bg-border" />
              <Button
                variant="outline"
                size="sm"
                className="h-7"
                disabled={selected.size === 0 || checking}
                onClick={() => void runCheck(selectedURLs)}
              >
                <FlaskConicalIcon className={"mr-1 size-3.5" + (checking ? " animate-pulse" : "")} />
                {tfNow("prox.i228", "检测选中")}
              </Button>
              <Button
                variant="outline"
                size="sm"
                className="h-7"
                disabled={selected.size === 0}
                onClick={removeSelected}
              >
                <Trash2Icon className="mr-1 size-3.5" />
                {tfNow("prox.i229", "删除选中")}
              </Button>
              <Button
                variant="outline"
                size="sm"
                className="h-7"
                disabled={deadIndexes.size + failedIndexes.size === 0}
                onClick={removeDead}
              >
                <AlertTriangleIcon className="mr-1 size-3.5" />
                {tfNow("prox.i230", "删除失效（")}{new Set([...deadIndexes, ...failedIndexes]).size}）
              </Button>
            </div>
          )}
          {entries.length === 0 && (
            <p className="py-3 text-sm text-muted-foreground">
              {tfNow("prox.i231", "暂无条目。用「批量导入」一次贴入整份代理列表，或点「添加」逐条录入 （http/https/socks5，支持 user:pass）。")}
            </p>
          )}
          {entries.map((e, i) => {
            const live = failuresByURL[e.url];
            const dead = deadURLs.has(e.url);
            return (
              <div
                key={i}
                className={
                  "flex flex-wrap items-center gap-2 rounded-md px-1 py-0.5" +
                  (selected.has(i) ? " bg-primary/5 ring-1 ring-primary/20" : "")
                }
              >
                <input
                  type="checkbox"
                  aria-label={tfNow("prox.i168", "选择第 {i} 条", { i: i + 1 })}
                  className="size-4 shrink-0 accent-primary"
                  checked={selected.has(i)}
                  onChange={() => toggleSelect(i)}
                />
                <Input
                  className="flex-1 font-mono text-xs"
                  placeholder="socks5://user:pass@1.2.3.4:1080"
                  value={e.url}
                  onChange={(ev) => update(i, { url: ev.target.value })}
                />
                <Input
                  className="w-36"
                  placeholder={tfNow("prox.i169", "名称(可选)")}
                  value={e.name}
                  onChange={(ev) => update(i, { name: ev.target.value })}
                />
                <div className="flex items-center gap-1">
                  <span className="text-xs text-muted-foreground">{tfNow("prox.i170", "权重")}</span>
                  <Input
                    className="w-16"
                    type="number"
                    min={1}
                    value={e.weight}
                    onChange={(ev) => update(i, { weight: Math.max(1, Number(ev.target.value) || 1) })}
                  />
                </div>
                <Switch checked={e.enabled} onCheckedChange={(v) => update(i, { enabled: v })} />
                {dead && (
                  <Badge variant="destructive" title={live?.last_fail}>
                    <AlertTriangleIcon className="mr-1 size-3" />
                    {tfNow("ag.i153", "熔断")} {live?.break_remaining}s
                  </Badge>
                )}
                {!dead && live && live.failures > 0 && <Badge variant="destructive">{tfNow("prox.i232", "连败")} {live.failures}</Badge>}
                {!dead && live?.last_ok && (
                  <Badge variant="secondary" title={tfNow("prox.i171", "最近成功 {lastOk}", { lastOk: live.last_ok })}>
                    {tfNow("he.available", "可用")}
                  </Badge>
                )}
                <Button
                  variant="ghost"
                  size="icon"
                  onClick={() => {
                    setEntries((p) => p.filter((_, j) => j !== i));
                    setSelected(new Set());
                    setCheckRows([]);
                  }}
                >
                  <Trash2Icon className="size-4" />
                </Button>
              </div>
            );
          })}
        </CardContent>
      </Card>
    </div>
  );
}
