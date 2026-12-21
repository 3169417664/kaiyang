"use client";

import * as React from "react";

import { toast } from "sonner";

import { Button } from "@/components/ui/button";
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
import { useCurrentUser } from "@/hooks/use-current-user";
import { api } from "@/lib/api";
import { tfNow } from "@/lib/i18n/now";

export function ChangePasswordDialog({
  open,
  onOpenChange,
}: {
  readonly open: boolean;
  readonly onOpenChange: (open: boolean) => void;
}) {
  const currentUser = useCurrentUser();
  const [oldPassword, setOldPassword] = React.useState("");
  const [newPassword, setNewPassword] = React.useState("");
  const [confirmPassword, setConfirmPassword] = React.useState("");
  const [saving, setSaving] = React.useState(false);

  // reset fields whenever the dialog closes
  React.useEffect(() => {
    if (!open) {
      setOldPassword("");
      setNewPassword("");
      setConfirmPassword("");
    }
  }, [open]);

  function submit(e: React.FormEvent) {
    e.preventDefault();
    if (!oldPassword || !newPassword) {
      toast.error(tfNow("shell.i005", "请填写当前密码和新密码"));
      return;
    }
    if (newPassword !== confirmPassword) {
      toast.error(tfNow("shell.i006", "两次输入的新密码不一致"));
      return;
    }
    setSaving(true);
    api
      .changePassword(oldPassword, newPassword)
      .then(() => {
        toast.success(tfNow("shell.i007", "密码已修改"));
        onOpenChange(false);
      })
      .catch((err) => toast.error(tfNow("shell.i008", "修改失败：{message}", { message: (err as Error).message })))
      .finally(() => setSaving(false));
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="sm:max-w-md">
        <form onSubmit={submit}>
          <DialogHeader>
            <DialogTitle>{tfNow("shell.changePassword", "修改密码")}</DialogTitle>
            <DialogDescription>
              {currentUser.username ? (
                <>
                  {tfNow("auth.changePassword.account", "当前账号：")}
                  <b>{currentUser.username}</b>
                  {tfNow("auth.changePassword.accountSep", "。")}
                </>
              ) : null}
              {tfNow("auth.changePassword.hint", "需先输入当前密码验证；修改后已签发的登录 token 仍有效直至过期。")}
            </DialogDescription>
          </DialogHeader>
          <div className="flex flex-col gap-3 py-4">
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="cp-old">{tfNow("shell.i009", "当前密码")}</Label>
              <Input
                id="cp-old"
                type="password"
                autoComplete="current-password"
                value={oldPassword}
                disabled={saving}
                onChange={(e) => setOldPassword(e.target.value)}
              />
            </div>
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="cp-new">{tfNow("setup.passwordLabel", "新密码")}</Label>
              <Input
                id="cp-new"
                type="password"
                autoComplete="new-password"
                value={newPassword}
                disabled={saving}
                onChange={(e) => setNewPassword(e.target.value)}
              />
            </div>
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="cp-confirm">{tfNow("shell.i010", "确认新密码")}</Label>
              <Input
                id="cp-confirm"
                type="password"
                autoComplete="new-password"
                value={confirmPassword}
                disabled={saving}
                onChange={(e) => setConfirmPassword(e.target.value)}
              />
            </div>
          </div>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={saving}>
              {tfNow("common.cancel", "取消")}
            </Button>
            <Button type="submit" disabled={saving}>
              {saving ? tfNow("shell.i011", "修改中…") : tfNow("shell.i012", "确认修改")}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
