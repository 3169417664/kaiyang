// 非组件模块的即时翻译（v0.4.138 补完）：lib/*、status 映射、API 错误文案等
// 无法挂 hook 的位置读取 pojun_locale cookie 取当前界面语言。
// 与 useT().tf 同语义：locale → en → zh-CN → 调用方兜底文案，绝不裸露键名。
// 语言切换由 LocaleProvider 触发上层重渲染，届时本模块按新 cookie 重新取值。
import { LOCALE_DEFAULT, type LocaleKey, normalizeLocale, translate, translateFallback } from "./core.ts";

export function nowLocale(): LocaleKey {
  if (typeof document === "undefined") return LOCALE_DEFAULT;
  const m = document.cookie.match(/(?:^|; )pojun_locale=([^;]*)/);
  return m ? normalizeLocale(decodeURIComponent(m[1])) : LOCALE_DEFAULT;
}

export function tNow(key: string, params?: Record<string, unknown>): string {
  return translate(nowLocale(), key, params);
}

export function tfNow(key: string, fallback: string, params?: Record<string, unknown>): string {
  return translateFallback(nowLocale(), key, fallback, params);
}
