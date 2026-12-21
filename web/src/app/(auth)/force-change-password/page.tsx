"use client";

import { useEffect, useState } from "react";

import { useRouter } from "next/navigation";

import { ShieldAlertIcon } from "lucide-react";

import { LanguageSwitcher } from "@/components/console/language-switcher";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { api } from "@/lib/api";
import { auth } from "@/lib/auth";
import { withBase } from "@/lib/base-path";
import { tfNow } from "@/lib/i18n/now";

// 首次登录强制改密：迁移过来的 admin 可能沿用旧弱密码，后端会阻塞除 /api/auth/* 外
// 的所有接口，直到这里改密成功。
export default function ForceChangePasswordPage() {
  const router = useRouter();
  const [currentPassword, setCurrentPassword] = useState("");
  const [newPassword, setNewPassword] = useState("");
  const [confirmPassword, setConfirmPassword] = useState("");
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    if (!auth.getToken()) router.replace(withBase("/login"));
  }, [router]);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError("");
    if (!currentPassword || !newPassword) {
      setError(tfNow("auth.forceChange.needAll", "请填写当前密码与新密码"));
      return;
    }
    if (newPassword !== confirmPassword) {
      setError(tfNow("auth.forceChange.mismatch", "两次输入的新密码不一致"));
      return;
    }
    if (newPassword.length < 8) {
      setError(tfNow("auth.forceChange.tooShort", "新密码长度至少 8 位"));
      return;
    }
    setLoading(true);
    try {
      const res = await api.changePassword(currentPassword, newPassword);
      if (res.token) auth.setToken(res.token);
      router.replace(withBase("/function/tasks"));
    } catch (err) {
      setError((err as Error)?.message || tfNow("auth.forceChange.failed", "修改密码失败"));
      setLoading(false);
    }
  }

  return (
    <div className="relative flex min-h-dvh items-center justify-center overflow-hidden p-6">
      <div className="absolute right-4 top-4 z-10">
        <LanguageSwitcher />
      </div>
      <div aria-hidden className="pointer-events-none absolute inset-0 bg-background">
        <div
          className="absolute inset-0 opacity-[0.15]"
          style={{
            backgroundImage:
              "linear-gradient(to right, var(--border) 1px, transparent 1px), linear-gradient(to bottom, var(--border) 1px, transparent 1px)",
            backgroundSize: "48px 48px",
            maskImage: "radial-gradient(ellipse 75% 65% at 50% 40%, black 20%, transparent 78%)",
            WebkitMaskImage: "radial-gradient(ellipse 75% 65% at 50% 40%, black 20%, transparent 78%)",
          }}
        />
      </div>
      <div className="relative w-full max-w-md">
        <Card className="border-border/60 shadow-xl backdrop-blur">
          <CardHeader className="items-center gap-2 text-center">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={withBase("/brand/kaiyang-mark.svg")} alt="KAIYANG 开阳" width={56} height={56} className="mx-auto" />
            <CardTitle className="flex items-center gap-2 text-xl">
              <ShieldAlertIcon className="size-5 text-primary" />
              {tfNow("auth.forceChange.title", "首次登录需修改密码")}
            </CardTitle>
            <CardDescription>
              {tfNow("auth.forceChange.description", "为保障平台安全，请先设置一个新的管理员密码。")}
            </CardDescription>
          </CardHeader>
          <CardContent>
            <form onSubmit={handleSubmit} className="flex flex-col gap-4">
              <div className="space-y-1.5">
                <Label htmlFor="fcp-current">{tfNow("auth.forceChange.current", "当前密码")}</Label>
                <Input
                  id="fcp-current"
                  type="password"
                  autoComplete="current-password"
                  value={currentPassword}
                  disabled={loading}
                  onChange={(e) => setCurrentPassword(e.target.value)}
                  autoFocus
                />
              </div>
              <div className="space-y-1.5">
                <Label htmlFor="fcp-new">{tfNow("auth.forceChange.new", "新密码")}</Label>
                <Input
                  id="fcp-new"
                  type="password"
                  autoComplete="new-password"
                  value={newPassword}
                  disabled={loading}
                  onChange={(e) => setNewPassword(e.target.value)}
                />
              </div>
              <div className="space-y-1.5">
                <Label htmlFor="fcp-confirm">{tfNow("auth.forceChange.confirm", "确认新密码")}</Label>
                <Input
                  id="fcp-confirm"
                  type="password"
                  autoComplete="new-password"
                  value={confirmPassword}
                  disabled={loading}
                  onChange={(e) => setConfirmPassword(e.target.value)}
                />
              </div>
              {error && <p className="text-destructive text-sm">{error}</p>}
              <Button type="submit" className="w-full" disabled={loading}>
                {loading
                  ? tfNow("auth.forceChange.submitting", "提交中…")
                  : tfNow("auth.forceChange.submit", "修改密码并进入平台")}
              </Button>
            </form>
          </CardContent>
        </Card>
      </div>
    </div>
  );
}
