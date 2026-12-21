"use client";

import * as React from "react";

import Link from "next/link";

import {
  CheckCircle2Icon,
  DownloadIcon,
  ExternalLinkIcon,
  Loader2Icon,
  PlugZapIcon,
  RefreshCwIcon,
  RotateCcwIcon,
  TriangleAlertIcon,
} from "lucide-react";
import { toast } from "sonner";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { useConfirm } from "@/components/ui/confirm-dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Progress } from "@/components/ui/progress";
import { api, sseUrl } from "@/lib/api";
import { withBase } from "@/lib/base-path";
import { tfNow } from "@/lib/i18n/now";
import type { UpdateCheck, UpdateProgress } from "@/lib/types";

/** 等待新版本上线的最长时间。一次升级要经过三次进程启动（暂存 → 换装 → 新版），
 *  每次都是秒级，三分钟足够覆盖慢磁盘和 Docker 容器重建。 */
const RESTART_TIMEOUT_MS = 180_000;

const PROXY_SOURCE_LABEL: Record<string, string> = {
  update: tfNow("settings.i128", "更新专用代理"),
  env: tfNow("settings.i129", "环境变量 POJUN_UPDATE_PROXY"),
  install: tfNow("he.proxy", "装机代理"),
  global: tfNow("shell.egress.source.global", "全局代理"),
  direct: tfNow("shell.egress.source.direct", "直连"),
};

function humanSize(n?: number): string {
  if (!n || n <= 0) return "";
  const units = ["B", "KB", "MB", "GB"];
  let v = n;
  let i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return `${v.toFixed(i === 0 ? 0 : 1)} ${units[i]}`;
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** 上次更新结果的人话描述；跨重启保留的记录让页面不是只看到一个变化的版本号。 */
function describeLastUpdate(info: UpdateCheck): string | null {
  const last = info.last_update;
  if (!last) return null;
  const when = last.at ? new Date(last.at).toLocaleString() : "";
  const suffix = when ? `（${when}）` : "";
  if (last.status === "failed") {
    return tfNow("settings.i130", "上次更新 {from} → {to} 失败：{error}{suffix}", {
      from: last.from,
      to: last.to,
      error: last.error || tfNow("he.i041", "未知原因"),
      suffix: suffix,
    });
  }
  if (last.status === "staged" && last.to === info.current) {
    return tfNow("settings.i131", "已更新到 {to}{suffix}", { to: last.to, suffix: suffix });
  }
  if (last.status === "running" || last.status === "staged") {
    return tfNow("settings.i132", "上次更新到 {to} 未完成（当前 {current}）{suffix}", {
      to: last.to,
      current: info.current,
      suffix: suffix,
    });
  }
  return tfNow("settings.i133", "上次更新：{from} → {to}{suffix}", { from: last.from, to: last.to, suffix: suffix });
}

/** /api/version（鉴权）：服务器版本 + 内嵌前端代次。 */
type ServerVersion = { version?: string; web_build?: string };
async function fetchServerVersion(): Promise<ServerVersion> {
  const r = await fetch(withBase("/api/version"), { cache: "no-store" });
  if (!r.ok) throw new Error(`HTTP ${r.status}`);
  return (await r.json()) as ServerVersion;
}

export function UpdateCard() {
  const confirm = useConfirm();
  const [info, setInfo] = React.useState<UpdateCheck | null>(null);
  const [checking, setChecking] = React.useState(true);
  const [progress, setProgress] = React.useState<UpdateProgress | null>(null);
  // 与 progress 分开：暂存完成后进程就没了，SSE 会断，此时要切到轮询 /api/health。
  const [restarting, setRestarting] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  // 更新镜像前缀候选：只加速 zip 下载；SHA256SUMS 恒走官方源（内容必须过官方校验）。
  const [mirrorInput, setMirrorInput] = React.useState("");
  const [savingMirrors, setSavingMirrors] = React.useState(false);
  const proxyLoaded = React.useRef(false);
  // 刷新后自动接回进行中的更新：attached 防重复，streamRef 保证只有一条 SSE。
  const attachedRef = React.useRef(false);
  const streamRef = React.useRef<EventSource | null>(null);

  // quiet 同时决定要不要绕过后端缓存：进页面时的自动检查用缓存（顶栏刚查过），
  // 用户手动点「检查更新」则强制回源，否则刚发布的版本要等缓存过期才看得到。
  const check = React.useCallback((quiet = false) => {
    setChecking(true);
    api
      .checkUpdate(!quiet)
      .then((r) => {
        setInfo(r);
        // 只在首次加载时回填，避免后台刷新覆盖用户正在编辑的输入。
        if (!proxyLoaded.current) {
          proxyLoaded.current = true;
          setMirrorInput(r.update_mirrors ?? "");
        }
        if (!quiet) {
          if (r.error) toast.error(tfNow("settings.i134", "检查更新失败：{error}", { error: r.error }));
          else if (r.has_update) toast.success(tfNow("settings.i135", "发现新版本 {latest}", { latest: r.latest }));
          else if (r.comparable) toast.success(tfNow("settings.i136", "当前已是最新版本"));
        }
      })
      .catch((e) => {
        if (!quiet) toast.error(tfNow("settings.i137", "检查更新失败：{message}", { message: (e as Error).message }));
      })
      .finally(() => setChecking(false));
  }, []);

  React.useEffect(() => {
    check(true);
  }, [check]);

  // 轮询 /api/version（鉴权）直到版本号变化。
  //
  // 判据必须是"版本变了"而不是"能连上了"：换装过程中旧版本会短暂地重新起来一次
  // （那一次只负责把 pojun.new 换上去然后立刻退出），只看连通性会误判成功。
  const waitForNewVersion = React.useCallback(async (baseline: { version: string; web_build: string }) => {
    setRestarting(true);
    // 两个基线都必须取自服务端：拿本页 <meta> 的 web_build 当基线时，一个停在旧
    // 构建的标签页会立刻判定"变了"，在换装真正发生前就误报成功并 reload。
    const fromVersion = baseline.version;
    const fromWebBuild = baseline.web_build;
    const deadline = Date.now() + RESTART_TIMEOUT_MS;
    while (Date.now() < deadline) {
      await sleep(2000);
      try {
        // /api/health 已去身份（公网指纹治理）：版本查询走鉴权的 /api/version。
        const r = await fetch(withBase("/api/version"), { cache: "no-store" });
        if (r.ok) {
          const j = (await r.json()) as { version?: string; web_build?: string };
          const versionChanged = !!j.version && j.version !== fromVersion;
          const webChanged = !!fromWebBuild && !!j.web_build && j.web_build !== fromWebBuild;
          if (versionChanged || webChanged) {
            toast.success(
              tfNow("settings.i138", "已更新到 {version}，正在重新加载页面", {
                version: j.version || tfNow("settings.i139", "新构建"),
              }),
            );
            await sleep(800);
            window.location.reload();
            return;
          }
        }
      } catch {
        // 重启窗口内连不上是预期的，继续轮询。
      }
    }
    setRestarting(false);
    setBusy(false);
    toast.error(
      tfNow(
        "settings.i140",
        "等待服务重启超时。若本次升级启用了 HTTPS，请改用 https:// 地址访问确认版本；否则检查后端日志，或确认 pojun 是通过 start.sh / start.bat 启动的。",
      ),
    );
  }, []);

  // 订阅更新进度。SSE 不走 Next 的 /api 重写（那层会缓冲，事件推不出来）。
  const openStream = React.useCallback(
    (baseline: { version: string; web_build: string }) => {
      streamRef.current?.close();
      const es = new EventSource(sseUrl("/api/update/stream"));
      streamRef.current = es;
      let settled = false;
      let watchdog = 0;
      const armWatchdog = () => {
        window.clearTimeout(watchdog);
        // 每次收到进度都重新计时：下载大包可能超过 90s，但完全无事件就不能
        // 一直把 busy 挂住（后端崩溃/SSE 400 时按钮会永久禁用）。
        watchdog = window.setTimeout(
          () => fail(tfNow("settings.i141", "更新进度中断：90 秒没有收到任何进度，请检查后端日志")),
          90_000,
        );
      };
      const finish = () => {
        settled = true;
        window.clearTimeout(watchdog);
        es.close();
        if (streamRef.current === es) streamRef.current = null;
      };
      const fail = (message: string) => {
        if (settled) return;
        finish();
        setBusy(false);
        setProgress(null);
        toast.error(message);
      };
      armWatchdog();
      es.onmessage = (ev) => {
        if (settled) return;
        armWatchdog();
        let p: UpdateProgress;
        try {
          p = JSON.parse(ev.data) as UpdateProgress;
        } catch {
          return;
        }
        setProgress(p);
        if (p.phase === "failed") {
          finish();
          setBusy(false);
          toast.error(tfNow("findings.i028", "更新失败：{message}", { message: p.error || p.message }));
          return;
        }
        if (p.phase === "staged") {
          finish();
          void waitForNewVersion(baseline);
        }
      };
      es.onerror = () => {
        if (settled) return;
        // 进程退出时 SSE 必然断开。先等几秒确认服务是否已经换成新版本：
        // 换上了就按成功走，没换上才把 busy 复位，避免按钮永久禁用。
        window.setTimeout(async () => {
          if (settled) return;
          try {
            const r = await fetch(withBase("/api/version"), { cache: "no-store" });
            if (r.ok) {
              const j = (await r.json()) as { version?: string };
              if (j.version && j.version !== baseline.version) {
                finish();
                setRestarting(true);
                toast.success(tfNow("settings.i138", "已更新到 {version}，正在重新加载页面", { version: j.version }));
                await sleep(800);
                window.location.reload();
                return;
              }
            }
          } catch {
            // 重启窗口内连不上是预期的，交给下面的失败复位。
          }
          fail(
            tfNow("settings.i142", "更新进度连接中断。若服务正在重启，请稍后刷新页面确认版本；否则请检查后端日志。"),
          );
        }, 3000);
      };
      return es;
    },
    [waitForNewVersion],
  );

  // 刷新/换标签页后：check 返回 running 就自动接回 SSE；staged 但进程还没退时直接等新版本。
  React.useEffect(() => {
    const cur = info;
    if (!cur || attachedRef.current) return;
    const st = cur.update;
    if (!st) return;
    // 接回的是别的标签页/上一次会话发起的更新，拿不到当时的服务端基线：
    // 只比 version，web_build 留空表示不比较，避免误判成功。
    const resumed = { version: cur.current, web_build: "" };
    if (st.running) {
      attachedRef.current = true;
      setBusy(true);
      setProgress(st);
      openStream(resumed);
    } else if (st.phase === "staged") {
      attachedRef.current = true;
      setBusy(true);
      setProgress(st);
      void waitForNewVersion(resumed);
    }
  }, [info, openStream, waitForNewVersion]);

  // 换装前先向仍然在线的服务端取一次基线：version 与 web_build 都取服务端的值。
  // 取不到时只比 version（web_build 留空 = 不比较），宁可变慢也不误报成功。
  const captureBaseline = React.useCallback(async (fallbackVersion: string) => {
    try {
      const j = await fetchServerVersion();
      return { version: j.version || fallbackVersion, web_build: j.web_build || "" };
    } catch {
      return { version: fallbackVersion, web_build: "" };
    }
  }, []);
  const doUpdate = async () => {
    if (!info) return;
    const from = info.current;
    const ok = await confirm({
      title: tfNow("settings.i143", "更新到 {latest}？", { latest: info.latest }),
      description:
        tfNow("settings.i144", "更新会重启程序，正在运行的任务会被中断。") +
        (info.mode === "docker"
          ? tfNow(
              "settings.i145",
              "\n\n容器内更新只替换程序本身，不会更新镜像里的 playwright / nmap 等工具链；若新版本依赖新工具，请改用 docker compose pull。",
            )
          : ""),
      confirmText: tfNow("settings.i146", "更新并重启"),
      destructive: true,
      wide: true,
    });
    if (!ok) return;
    const baseline = await captureBaseline(from);

    setBusy(true);
    setProgress({ phase: "downloading", percent: 0, message: tfNow("settings.i147", "准备中…") });
    const es = openStream(baseline);
    api.applyUpdate().catch((e) => {
      es.close();
      if (streamRef.current === es) streamRef.current = null;
      setBusy(false);
      setProgress(null);
      const message = (e as Error).message || "";
      // 刷新前一刻刚好开始了另一次更新：接回它的进度，而不是只弹一句 409。
      if (message.includes(tfNow("settings.i148", "已有一个更新"))) {
        toast.info(tfNow("settings.i149", "已有更新正在进行，正在接入进度…"));
        attachedRef.current = false; // 允许 effect 重新接入（此前可能因断流已放弃）
        check(true); // 静默刷新 check，上面的 effect 会自动订阅 SSE
        return;
      }
      toast.error(tfNow("settings.i150", "启动更新失败：{message}", { message: message }));
    });
  };

  const doRollback = async () => {
    if (!info) return;
    const ok = await confirm({
      title: tfNow("settings.i151", "回滚到上一版本？"),
      description: tfNow(
        "settings.i152",
        "程序会重启，正在运行的任务会被中断。\n数据库结构不会回退，旧版本可能无法识别新版写入的数据。",
      ),
      confirmText: tfNow("settings.i153", "回滚并重启"),
      destructive: true,
    });
    if (!ok) return;
    const baseline = await captureBaseline(info.current);
    setBusy(true);
    api
      .rollbackUpdate()
      .then(() => {
        toast.success(tfNow("settings.i154", "已切换到上一版本，正在重启…"));
        void waitForNewVersion(baseline);
      })
      .catch((e) => {
        setBusy(false);
        toast.error(tfNow("settings.i155", "回滚失败：{message}", { message: (e as Error).message }));
      });
  };

  const saveUpdateMirrors = () => {
    setSavingMirrors(true);
    api
      .setSettings({ update_mirrors: mirrorInput.trim() })
      .then(() => {
        toast.success(
          tfNow("settings.i157", "镜像候选已保存。大文件将优先走探测健康的镜像，SHA256SUMS 仍走官方源校验。"),
        );
        check(false);
      })
      .catch((e) => toast.error(tfNow("findings.i050", "保存失败：{message}", { message: (e as Error).message })))
      .finally(() => setSavingMirrors(false));
  };

  const phase = progress?.phase;
  const showProgress = busy || restarting;
  // 失败可能来自本次会话的 SSE（progress），也可能来自刷新后的 check（info.update）。
  const failedProgress =
    !busy && !restarting
      ? progress?.phase === "failed"
        ? progress
        : info?.update?.phase === "failed"
          ? info.update
          : null
      : null;
  // 只有下载阶段拿得到真实百分比（按 Content-Length 算）。校验/解压/等待重启都是
  // 时长不可知的阶段，进度条填满并加个脉冲动画表示"在忙但说不准还要多久"。
  const downloading = !restarting && phase === "downloading";
  const pct = downloading ? Math.max(progress?.percent ?? 0, 0) : 100;
  const lastLine = info ? describeLastUpdate(info) : null;

  return (
    // 设置页是多列瀑布流布局，卡片自己负责行间距并禁止跨列断开（见 page.tsx 的注释）。
    <Card className="mb-4 break-inside-avoid md:mb-6">
      <CardHeader>
        <CardTitle className="flex items-center gap-2 text-base">
          <DownloadIcon className="size-4" />
          {tfNow("settings.i512", "版本与更新")}
        </CardTitle>
        <CardDescription>
          {tfNow("settings.i158", "从 GitHub 检查并安装新版本。更新会重启程序，正在运行的任务会被中断。")}
        </CardDescription>
      </CardHeader>
      <CardContent className="space-y-4">
        {/* 更新镜像：只加速 zip 资产下载（弱网断点续传 + 多候选轮换）；校验清单恒走官方。 */}
        <div className="flex flex-col gap-2 rounded-lg border bg-muted/30 p-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <Label htmlFor="update-mirrors" className="text-sm">
              {tfNow("settings.i517", "下载镜像候选")}
            </Label>
            <span className="text-muted-foreground text-xs">
              {tfNow("settings.i518", "留空 = 内置候选自动探测；镜像内容仍须通过官方 SHA256 校验")}
            </span>
          </div>
          <div className="flex items-center gap-2">
            <Input
              id="update-mirrors"
              autoComplete="off"
              className="font-mono text-xs"
              placeholder={tfNow("settings.i161", "https://gh-proxy.com,https://ghproxy.net（逗号分隔，可留空）")}
              value={mirrorInput}
              disabled={!info || savingMirrors}
              onChange={(e) => setMirrorInput(e.target.value)}
            />
            <Button
              type="button"
              size="sm"
              variant="outline"
              onClick={saveUpdateMirrors}
              disabled={!info || savingMirrors}
            >
              {tfNow("common.save", "保存")}
            </Button>
          </div>
          {info && !!info.update_mirrors_effective?.length && (
            <p className="text-muted-foreground text-xs">
              {tfNow("settings.i519", "生效候选")} {info.update_mirrors_effective.length} {tfNow("settings.i520", "个（下载时逐个探测，健康的优先；全部失败自动回退官方源）。断点续传与重试已内置：升级中断后重新点击「立即更新」会从已下载字节继续。")}
            </p>
          )}
          <p className="text-muted-foreground text-xs">
            {tfNow("settings.i521", "公益镜像站存活期短，无法保证可用性；无论走哪个源，SHA256 校验不过都不会安装。 Docker形态不走此链路（镜像升级由 compose 拉取）。")}
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2 text-sm">
          <span className="text-muted-foreground">{tfNow("settings.i162", "当前版本")}</span>
          <Badge variant="secondary" className="font-mono">
            {info?.current ?? "…"}
          </Badge>
          {info && (
            <>
              <Badge variant="outline" className="font-mono">
                {info.os}/{info.arch}
              </Badge>
              <Badge variant="outline">{info.mode === "docker" ? "Docker" : tfNow("settings.i163", "独立程序")}</Badge>
            </>
          )}
          {info?.latest && (
            <>
              <span className="text-muted-foreground">{tfNow("settings.i164", "最新版本")}</span>
              <Badge variant={info.has_update ? "default" : "secondary"} className="font-mono">
                {info.latest}
              </Badge>
            </>
          )}
          {info?.html_url && (
            <a
              href={info.html_url}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 text-muted-foreground text-xs underline-offset-4 hover:underline"
            >
              {tfNow("settings.i522", "更新日志")} <ExternalLinkIcon className="size-3" />
            </a>
          )}
        </div>

        {info?.boot_notice && (
          <p className="flex items-start gap-2 rounded-md border border-warning/40 bg-warning/10 p-2 text-warning text-xs">
            <TriangleAlertIcon className="mt-0.5 size-3.5 shrink-0" />
            {info.boot_notice}
          </p>
        )}

        {info?.error && (
          <p className="flex items-start gap-2 rounded-md border border-destructive/40 bg-destructive/10 p-2 text-destructive text-xs">
            <TriangleAlertIcon className="mt-0.5 size-3.5 shrink-0" />
            {tfNow("settings.i523", "检查更新失败：")}{info.error}
          </p>
        )}

        {/* 上次更新结果（跨重启保留）：成功/失败/未完成都能在刷新后看到。 */}
        {lastLine && (
          <p
            className={
              info?.last_update?.status === "failed"
                ? "flex items-start gap-2 rounded-md border border-destructive/40 bg-destructive/10 p-2 text-destructive text-xs"
                : "flex items-start gap-2 text-muted-foreground text-xs"
            }
          >
            {info?.last_update?.status === "failed" ? (
              <TriangleAlertIcon className="mt-0.5 size-3.5 shrink-0" />
            ) : (
              <CheckCircle2Icon className="mt-0.5 size-3.5 shrink-0 text-emerald-600" />
            )}
            {lastLine}
          </p>
        )}

        <p className="text-muted-foreground text-xs">
          {tfNow("settings.i524", "检查和下载更新优先使用「")}
          <Link href="/system/hostenv#install-proxy-settings" className="underline underline-offset-4">
            {tfNow("settings.i525", "宿主环境 → 装机代理")}
          </Link>
          {tfNow("settings.i526", "」（也可由")} <code>POJUN_INSTALL_PROXY</code> {tfNow("settings.i527", "提供）。未配置装机代理时才使用全局代理，两者都未配置时直连。")}
          {info?.mode === "docker" &&
            tfNow(
              "settings.i165",
              "Docker 桥接网络下，127.0.0.1 指向容器自身。代理若运行在宿主机上，请填容器可访问的地址。",
            )}
        </p>

        {info && !info.comparable && info.reason && <p className="text-muted-foreground text-xs">{info.reason}</p>}

        {info?.has_update && info.asset_available === false && (
          <p className="flex items-start gap-2 rounded-md border border-destructive/40 bg-destructive/10 p-2 text-destructive text-xs">
            <TriangleAlertIcon className="mt-0.5 size-3.5 shrink-0" />
            {info.latest} {tfNow("settings.i528", "没有提供")} {info.os}/{info.arch} {tfNow("settings.i529", "的发布包（缺少")} {info.asset}{tfNow("settings.i530", "），无法自动更新。")}
          </p>
        )}

        {info?.has_update && info.asset_available !== false && (
          <p className="text-muted-foreground text-xs">
            {tfNow("settings.i531", "将下载")} <span className="font-mono">{info.asset}</span>
            {info.size ? `（${humanSize(info.size)}）` : ""}{tfNow("settings.i532", "，校验 SHA256 并冒烟测试后才会替换，失败自动保留当前版本。")}
          </p>
        )}

        {info && !info.has_update && info.comparable && !info.error && (
          <p className="flex items-center gap-2 text-muted-foreground text-xs">
            <CheckCircle2Icon className="size-3.5 text-success" />
            {tfNow("settings.i533", "当前已是最新版本。")}
          </p>
        )}

        {info?.mode === "docker" && info.has_update && (
          <p className="text-muted-foreground text-xs">
            {tfNow("settings.i534", "Docker 下的更新只替换程序本身，不更新镜像里的 playwright / nmap 等工具链，且")}
            <span className="font-mono"> docker compose up -d </span>
            {tfNow("settings.i535", "重建容器后会退回镜像自带的版本。需要连镜像一起升级请执行")}
            <span className="font-mono"> docker compose pull pojun &amp;&amp; docker compose up -d pojun</span>。
          </p>
        )}

        {showProgress && (
          <div className="space-y-1.5">
            <Progress value={pct} className={downloading ? undefined : "animate-pulse"} />
            <p className="text-muted-foreground text-xs">
              {restarting
                ? tfNow("settings.i166", "正在重启并应用新版本，请稍候（页面会自动刷新）…")
                : progress?.message}
            </p>
          </div>
        )}

        {failedProgress && (
          <p className="flex items-start gap-2 rounded-md border border-destructive/40 bg-destructive/10 p-2 text-destructive text-xs">
            <TriangleAlertIcon className="mt-0.5 size-3.5 shrink-0" />
            {failedProgress.message || tfNow("settings.i167", "更新失败")}
            {failedProgress.error ? `：${failedProgress.error}` : ""}
          </p>
        )}

        <div className="flex flex-wrap gap-2">
          <Button variant="outline" size="sm" onClick={() => check(false)} disabled={checking || busy || restarting}>
            <RefreshCwIcon className={checking ? "size-4 animate-spin" : "size-4"} />
            {tfNow("settings.i536", "检查更新")}
          </Button>
          <Button
            size="sm"
            onClick={doUpdate}
            disabled={busy || restarting || !info?.has_update || info?.asset_available === false}
          >
            <DownloadIcon className="size-4" />
            {info?.has_update
              ? tfNow("settings.i168", "更新到 {latest}", { latest: info.latest })
              : tfNow("settings.i169", "立即更新")}
          </Button>
          {info?.has_backup && (
            <Button variant="ghost" size="sm" onClick={doRollback} disabled={busy || restarting}>
              <RotateCcwIcon className="size-4" />
              {tfNow("settings.i537", "回滚到上一版本")}
            </Button>
          )}
        </div>

        <p className="text-muted-foreground text-xs">
          {tfNow("settings.i538", "一键更新依赖守护脚本重启程序。请通过")} <span className="font-mono">start.sh</span>{tfNow("settings.i539", "（Windows 为")}
          <span className="font-mono"> start.bat</span>{tfNow("settings.i540", "）启动 KAIYANG；直接运行 kaiyang 本体时，程序退出后不会被自动拉起。")}
        </p>
      </CardContent>
    </Card>
  );
}
