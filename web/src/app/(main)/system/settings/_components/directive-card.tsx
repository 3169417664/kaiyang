"use client";

import * as React from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";
import { Textarea } from "@/components/ui/textarea";
import { api } from "@/lib/api";

export function DirectiveCard({ className }: { className?: string }) {
  const [text, setText] = React.useState("");
  const [enabled, setEnabled] = React.useState(false);
  const [saving, setSaving] = React.useState(false);

  React.useEffect(() => {
    api.settings().then((s) => {
      setText(s.operator_directive ?? "");
      setEnabled(s.operator_directive_enabled ?? false);
    }).catch(() => {});
  }, []);

  async function save() {
    setSaving(true);
    try {
      await api.setSettings({ operator_directive: text, operator_directive_enabled: enabled });
      toast.success("运营指令已保存");
    } catch (e) {
      toast.error((e as Error).message || "保存失败");
    } finally {
      setSaving(false);
    }
  }

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle className="text-base">运营指令</CardTitle>
        <CardDescription>
          仅注入执行面与对话 Agent（worker / pentest / mainagent 等），planner 不注入。
          只做运营策略与角色标记消毒，不包含拒答词表改写或安全策略绕过。
        </CardDescription>
      </CardHeader>
      <CardContent className="space-y-3">
        <div className="flex items-center gap-3">
          <Switch checked={enabled} onCheckedChange={setEnabled} id="operator-directive-on" />
          <Label htmlFor="operator-directive-on">启用运营指令</Label>
        </div>
        <Textarea
          value={text}
          onChange={(e) => setText(e.target.value)}
          rows={6}
          placeholder="例如：所有回复使用简体中文；执行动作前先说明目的与范围；不主动扩大授权范围。"
        />
        <div className="flex justify-end">
          <Button onClick={save} disabled={saving}>{saving ? "保存中…" : "保存"}</Button>
        </div>
      </CardContent>
    </Card>
  );
}
