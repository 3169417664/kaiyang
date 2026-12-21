"use client";

import * as React from "react";

import { CheckIcon, LanguagesIcon } from "lucide-react";

import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { RadioGroup, RadioGroupItem } from "@/components/ui/radio-group";
import { api } from "@/lib/api";
import { LOCALE_OPTIONS, type LocaleKey } from "@/lib/i18n/core";
import { useLocaleState } from "@/lib/i18n/locale-state";

// 界面语言卡片：客户端 cookie 即时生效，并写入 settings.ui_locale 供后端/多端对账。
export function LanguageCard() {
  const { locale, setLocale } = useLocaleState();
  const t = (zh: string, en: string) => (locale === "en" ? en : zh);
  const change = async (v: string) => {
    try {
      await api.setSettings({ ui_locale: v });
    } catch {
      // 服务端持久化失败不阻塞本地切换
    }
    setLocale(v as LocaleKey);
  };

  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2 text-base">
          <LanguagesIcon className="size-4" />
          {t("界面语言", "Interface language")}
        </CardTitle>
        <CardDescription>
          {t(
            "控制台界面显示语言；保存后立即生效，浏览器会记住选择。",
            "Console display language; applies immediately and the browser remembers your choice.",
          )}
        </CardDescription>
      </CardHeader>
      <CardContent>
        <RadioGroup
          value={locale}
          onValueChange={(v) => void change(v)}
          className="grid gap-2 sm:grid-cols-2"
        >
          {LOCALE_OPTIONS.map((o) => (
            <Label
              key={o.value}
              htmlFor={"locale-" + o.value}
              className="flex cursor-pointer items-center gap-2 rounded-md border p-2.5 text-sm hover:bg-muted/40 has-[[data-state=checked]]:border-primary"
            >
              <RadioGroupItem id={"locale-" + o.value} value={o.value} />
              <span>{o.label}</span>
              {o.value === locale ? <CheckIcon className="ml-auto size-4 text-primary" /> : null}
            </Label>
          ))}
        </RadioGroup>
      </CardContent>
    </Card>
  );
}
