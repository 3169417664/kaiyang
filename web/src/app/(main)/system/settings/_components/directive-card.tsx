"use client";

import * as React from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";
import { Textarea } from "@/components/ui/textarea";
import { api } from "@/lib/api";

// 运营指令设置卡。只放一个开关 + 一段自由文本，段文本是管理员自己的运营策略，
// 原样追加到执行面/对话 Agent 的系统提示尾部；不改写模型拒答词表。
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
          追加在系统提示尾部：worker / pentest / mainagent 等执行面与对话 Agent 会带上，
          planner 与 goals / judge 等内部 Agent 不带。只做运营策略注入与角色标记消毒。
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
