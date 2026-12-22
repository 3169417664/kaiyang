"use client";

import * as React from "react";

import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { api } from "@/lib/api";

// 资产测绘 API 凭据卡（FOFA / Hunter / Quake）。
//
// 三件事：
//   1. key 一次填好，所有任务复用——不再每个任务让模型现填；
//   2. 接口只回 has_key，页面永远不显示原文；已存过的 key 在输入框里显示成
//      「已保存」占位，回存时后端识别掩码、保留原值；
//   3. 「测试」按钮用一条最小查询验活，避免到实战才发现额度用完/语法不对。
type ReconKeyState = {
  fofa_email: string;
  fofa_key: string;
  hunter_key: string;
  quake_key: string;
  icp_base: string;
  icp_key: string;
};

const MASKED = "__masked__";

export function ReconKeysCard({ className }: { className?: string }) {
  const [state, setState] = React.useState<ReconKeyState>({
    fofa_email: "", fofa_key: "", hunter_key: "", quake_key: "",
    icp_base: "https://api2.wer.plus", icp_key: "",
  });
  const [has, setHas] = React.useState<Record<string, boolean>>({});
  const [saving, setSaving] = React.useState(false);
  const [testing, setTesting] = React.useState<string>("");

  const load = React.useCallback(() => {
    api.reconKeys().then((r) => {
      setHas({
        fofa: !!r.fofa?.has_key,
        hunter: !!r.hunter?.has_key,
        quake: !!r.quake?.has_key,
        icp: !!r.icp?.has_key,
      });
      setState({
        fofa_email: r.fofa?.email ?? "",
        // 已保存的 key 用掩码占位：既提示"已配置"，又保证回存时后端保留原值。
        fofa_key: r.fofa?.has_key ? MASKED : "",
        hunter_key: r.hunter?.has_key ? MASKED : "",
        quake_key: r.quake?.has_key ? MASKED : "",
        icp_base: r.icp?.base_url || "https://api2.wer.plus",
        icp_key: r.icp?.has_key ? MASKED : "",
      });
    }).catch(() => {});
  }, []);

  React.useEffect(load, [load]);

  async function save() {
    setSaving(true);
    try {
      await api.saveReconKeys(state);
      toast.success("资产测绘凭据已保存");
      load();
    } catch (e) {
      toast.error((e as Error).message || "保存失败");
    } finally {
      setSaving(false);
    }
  }

  async function test(provider: "fofa" | "hunter" | "quake" | "icp") {
    setTesting(provider);
    try {
      const r = await api.testReconKey(provider);
      if (r.ok) toast.success(`${provider === "icp" ? "综合备案查询" : provider.toUpperCase()}：${r.message}`);
      else toast.error(`${provider === "icp" ? "综合备案查询" : provider.toUpperCase()}：${r.message}`);
    } catch (e) {
      toast.error((e as Error).message || "测试失败");
    } finally {
      setTesting("");
    }
  }

  const providerOf = (key: string): "fofa" | "hunter" | "quake" | "icp" | null => {
    if (key === "fofa_key") return "fofa";
    if (key === "hunter_key") return "hunter";
    if (key === "quake_key") return "quake";
    if (key === "icp_key") return "icp";
    return null;
  };

  const field = (
    key: keyof ReconKeyState,
    label: string,
    placeholder: string,
    stored: boolean,
  ) => {
    const provider = providerOf(key);
    const textInput = key === "fofa_email" || key === "icp_base";
    return (
      <div className="space-y-1.5">
        <Label htmlFor={`recon-${key}`}>{label}</Label>
        <div className="flex gap-2">
          <Input
            id={`recon-${key}`}
            type={textInput ? "text" : "password"}
            value={state[key]}
            placeholder={stored ? "已保存（留空即保留）" : placeholder}
            onChange={(e) => setState((s) => ({ ...s, [key]: e.target.value }))}
          />
          {provider && (
            <Button variant="outline" size="sm" disabled={testing !== ""} onClick={() => test(provider)}>
              {testing === provider ? "测试中…" : "测试"}
            </Button>
          )}
        </div>
      </div>
    );
  };

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle className="text-base">资产测绘 API</CardTitle>
        <CardDescription>
          FOFA / 奇安信 Hunter / 360 Quake 的 key 统一填在这里，所有任务复用；
          平台代查，key 不会进入 Agent 上下文或 Bash 环境。填完点「测试」确认额度与语法可用。
          <br />
          综合备案查询：Agent 信息收集默认按企业名/域名/备案号查网站、APP、小程序（默认三类全查）；
          填写服务地址与 API Key 后由平台代查，结果用 insert_assets 登记进资产图。
        </CardDescription>
      </CardHeader>
      <CardContent className="space-y-3">
        <div className="grid gap-3 md:grid-cols-2">
          {field("fofa_email", "FOFA 账号邮箱", "name@example.com", has.fofa ?? false)}
          {field("fofa_key", "FOFA API Key", "FOFA 个人中心获取", has.fofa ?? false)}
          {field("hunter_key", "Hunter API Key", "奇安信 Hunter 个人中心获取", has.hunter ?? false)}
          {field("quake_key", "Quake API Token", "360 Quake 个人中心获取", has.quake ?? false)}
          {field("icp_base", "综合备案查询 API 地址", "https://api2.wer.plus", false)}
          {field("icp_key", "综合备案查询 API Key", "镜芯 API 密钥管理获取", has.icp ?? false)}
        </div>
        <div className="flex justify-end">
          <Button onClick={save} disabled={saving}>{saving ? "保存中…" : "保存"}</Button>
        </div>
      </CardContent>
    </Card>
  );
}
