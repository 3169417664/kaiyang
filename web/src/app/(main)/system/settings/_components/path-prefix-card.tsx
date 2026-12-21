"use client";

import * as React from "react";

import { Loader2Icon, RouteIcon, SaveIcon, ShuffleIcon } from "lucide-react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";
import { api } from "@/lib/api";
import { tfNow } from "@/lib/i18n/now";
import type { AdminHardening } from "@/lib/types";

// 路径前缀（issue #34）。保存后服务端立即按新前缀服务；本页 JS 里的前缀是
// 构建期哨兵被替换后的旧值，因此必须用响应里的新前缀跳转，不能调用 withBase。
export function PathPrefixCard() {
  const [info, setInfo] = React.useState<AdminHardening | null>(null);
  const [loading, setLoading] = React.useState(true);
  const [loadError, setLoadError] = React.useState<string | null>(null);
  const [enabled, setEnabled] = React.useState(false);
  const [prefix, setPrefix] = React.useState("");
  const [password, setPassword] = React.useState("");
  const [saving, setSaving] = React.useState(false);

  const apply = React.useCallback((v: AdminHardening) => {
    setInfo(v);
    setEnabled(v.path_prefix_enabled);
    setPrefix(v.path_prefix || "");
    setLoadError(null);
  }, []);

  const load = React.useCallback(async () => {
    setLoading(true);
    try {
      apply(await api.adminHardening());
    } catch (e) {
      setLoadError(e instanceof Error ? e.message : tfNow("settings.i001", "读取加固配置失败"));
    } finally {
      setLoading(false);
    }
  }, [apply]);

  React.useEffect(() => {
    void load();
  }, [load]);

  const randomize = () => {
    const buf = new Uint8Array(8);
    crypto.getRandomValues(buf);
    const hex = Array.from(buf, (b) => b.toString(16).padStart(2, "0")).join("");
    setPrefix(`/p-${hex}`);
  };

  const save = async () => {
    if (!password.trim()) {
      toast.error(tfNow("settings.i002", "请输入当前管理员密码"));
      return;
    }
    const nextPrefix = prefix.trim();
    if (enabled && !/^\/[A-Za-z0-9_-]{3,64}$/.test(nextPrefix)) {
      toast.error(tfNow("settings.i025", "前缀必须以 / 开头，只含字母、数字、_ 与 -，长度 3–64"));
      return;
    }
    setSaving(true);
    try {
      const r = await api.saveAdminHardening({
        current_password: password,
        path_prefix_enabled: enabled,
        path_prefix: nextPrefix,
      });
      apply(r.settings);
      setPassword("");
      const wasEnabled = info?.path_prefix_enabled;
      const next = r.settings.path_prefix;
      if (enabled && next) {
        toast.success(tfNow("settings.i026", "路径前缀已启用，正在跳转到新地址…"));
        // 用服务端返回的新前缀，不能用旧页面里的 withBase。
        window.location.href = next + "/";
        return;
      }
      if (wasEnabled && !enabled) {
        toast.success(tfNow("settings.i027", "路径前缀已关闭，正在返回根路径…"));
        window.location.href = "/"; // base-path-allow: 关闭前缀后必须离开旧前缀回到根
        return;
      }
      toast.success(tfNow("settings.i028", "已保存，立即生效"));
    } catch (e) {
      toast.error(e instanceof Error ? e.message : tfNow("common.saveFailed", "保存失败"));
    } finally {
      setSaving(false);
    }
  };

  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2 text-base">
          <RouteIcon className="size-4" />
          {tfNow("settings.i446", "路径前缀")}
        </CardTitle>
        <CardDescription>
          {tfNow("settings.i327", "启用后，管理面的页面、API、SSE 与静态资源只在该前缀下可达，其它路径一律 404。 这是")}
          {tfNow("settings.i029", "不可发现性")}
          {tfNow("settings.i328", "而不是认证边界；真正的门禁仍是 Host 白名单 + JWT + TOTP。默认关闭。")}
        </CardDescription>
      </CardHeader>
      <CardContent className="space-y-4">
        {loading ? (
          <div className="flex items-center gap-2 text-muted-foreground text-sm">
            <Loader2Icon className="size-4 animate-spin" />
            {tfNow("settings.i427", "正在读取配置…")}
          </div>
        ) : loadError ? (
          <div className="space-y-2">
            <p className="text-destructive text-sm">{loadError}</p>
            <Button variant="outline" size="sm" onClick={() => void load()}>
              {tfNow("common.retry", "重试")}
            </Button>
          </div>
        ) : (
          <>
            <div className="flex items-center justify-between gap-3 rounded-md border border-border/60 p-3">
              <div>
                <div className="text-sm font-medium">{tfNow("settings.i030", "启用路径前缀")}</div>
                <div className="text-xs text-muted-foreground">
                  {tfNow("settings.i447", "关闭时管理面在根路径（与升级前一致）。改动保存后立即生效，需要刷新页面。")}
                </div>
              </div>
              <Switch
                aria-label={tfNow("settings.i030", "启用路径前缀")}
                checked={enabled}
                onCheckedChange={setEnabled}
                disabled={saving}
              />
            </div>

            <div className="space-y-1.5">
              <Label htmlFor="path-prefix">{tfNow("settings.i031", "前缀")}</Label>
              <div className="flex gap-2">
                <Input
                  id="path-prefix"
                  value={prefix}
                  onChange={(e) => setPrefix(e.target.value)}
                  placeholder="/p-0123456789abcdef"
                  className="font-mono"
                  disabled={saving || !enabled}
                />
                <Button type="button" variant="outline" onClick={randomize} disabled={saving || !enabled}>
                  <ShuffleIcon className="mr-1 size-4" />
                  {tfNow("settings.i448", "随机生成")}
                </Button>
              </div>
              <p className="text-xs text-muted-foreground">
                {tfNow("settings.i449", "只允许字母、数字、")}<code>_</code> {tfNow("settings.i032", "与")} <code>-</code>
                {tfNow("settings.i033", "，以")} <code>/</code> {tfNow("settings.i450", "开头、不以")}
                <code>/</code> {tfNow("settings.i034", "结尾；保留段")} <code>/api</code>、<code>/_next</code>、
                <code>/login</code>、<code>/setup</code> {tfNow("settings.i451", "不可用。关闭前缀时保留配置，便于再次启用。")}
              </p>
            </div>

            {enabled ? (
              <div className="rounded-md border border-amber-500/40 bg-amber-500/5 p-3 text-xs">
                {tfNow("settings.i452", "保存后当前页面会跳转到")}{" "}
                <code className="font-mono">{prefix.trim() || tfNow("settings.i035", "（未填写）")}/</code>{tfNow("settings.i453", "。安装器、Docker healthcheck 与监控仍探测根")} <code>GET /api/health</code>{tfNow("settings.i454", "（唯一豁免）； 其它根路径将返回404。反向代理必须使用不带 URI 的")} <code>proxy_pass http://127.0.0.1:8787;</code>
                {tfNow("settings.i455", "，否则前缀会被反代提前剥掉。")}
              </div>
            ) : null}

            <div className="flex flex-col gap-2 border-t pt-3 sm:flex-row sm:items-end">
              <div className="flex-1 space-y-1.5">
                <Label htmlFor="path-prefix-password">{tfNow("settings.i007", "当前管理员密码")}</Label>
                <Input
                  id="path-prefix-password"
                  type="password"
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  placeholder={tfNow("settings.i008", "修改安全边界必须再次验证密码")}
                  autoComplete="current-password"
                  disabled={saving}
                />
              </div>
              <Button onClick={() => void save()} disabled={saving || !password.trim()}>
                {saving ? <Loader2Icon className="mr-1 size-4 animate-spin" /> : <SaveIcon className="mr-1 size-4" />}
                {tfNow("common.save", "保存")}
              </Button>
            </div>
          </>
        )}
      </CardContent>
    </Card>
  );
}
