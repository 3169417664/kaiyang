"use client";

import * as React from "react";

import {
  ArrowLeftIcon,
  ArrowRightIcon,
  CheckIcon,
  ChevronDownIcon,
  EyeIcon,
  EyeOffIcon,
  ImageIcon,
  Loader2Icon,
  PlugZapIcon,
  RefreshCwIcon,
  SaveIcon,
  SparklesIcon,
  ZapIcon,
} from "lucide-react";
import { toast } from "sonner";

import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from "@/components/ui/collapsible";
import { useConfirm } from "@/components/ui/confirm-dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";
import {
  Select,
  SelectContent,
  SelectGroup,
  SelectItem,
  SelectLabel,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle } from "@/components/ui/sheet";
import { Switch } from "@/components/ui/switch";
import { Textarea } from "@/components/ui/textarea";
import { api } from "@/lib/api";
import { tfNow } from "@/lib/i18n/now";
import type { LLMPreset, LLMProfile, LLMRetryOverride, LLMURLHint } from "@/lib/types";
import { cn } from "@/lib/utils";

import { ProfileRetryFields, ZERO_OVERRIDE } from "./retry";
import {
  CUSTOM_UA,
  EFFORT_LEVELS,
  fromStore,
  humanizeTestError,
  MAX_TOKENS_FIELD_HINTS,
  MAX_TOKENS_FIELDS,
  NONE,
  THINKING_TYPES,
  toStore,
  UA_BROWSER_PRESETS,
  UA_PRESETS,
  UA_TOOL_PRESETS,
} from "./shared";

const CATEGORY_LABELS: Record<string, string> = {
  official: tfNow("llm.i015", "官方"),
  aggregate: tfNow("llm.i016", "聚合"),
  relay: tfNow("llm.i017", "中转"),
  local: tfNow("llm.i018", "本地"),
  custom: tfNow("ag.custom", "自定义"),
};

const CATEGORY_DOTS: Record<string, string> = {
  official: "bg-emerald-500",
  aggregate: "bg-sky-500",
  relay: "bg-amber-500",
  local: "bg-violet-500",
  custom: "bg-amber-500",
};

const FORMAT_LABELS: Record<string, string> = {
  anthropic: tfNow("llm.i019", "Anthropic 协议"),
  openai: tfNow("llm.i020", "OpenAI 协议"),
  "openai-responses": tfNow("llm.i021", "OpenAI Responses 协议"),
};

// 视觉三态：存库 ''=自动，UI 用 NONE 哨兵；on/off 原样。
const VISION_MODES: { value: string; label: string }[] = [
  { value: NONE, label: tfNow("llm.i022", "自动（按模型推断）") },
  { value: "on", label: tfNow("llm.i023", "支持图片输入") },
  { value: "off", label: tfNow("llm.i024", "仅文本（不发图片）") },
];

// 结论来源文案：让用户知道「支持/不支持」是实测、用户指定还是猜的。
const VISION_SOURCE_LABELS: Record<string, string> = {
  profile: tfNow("llm.i025", "用户指定"),
  probe: tfNow("llm.i026", "已探测"),
  preset: tfNow("llm.i027", "厂商预设"),
  name: tfNow("llm.i028", "模型名推断"),
  default: tfNow("llm.i029", "默认（未识别为视觉模型）"),
};

export function ProfileSheet({
  profile,
  open,
  onOpenChange,
  onSaved,
  promptMaxRunes = 0,
}: {
  profile: LLMProfile | null; // null = 新建（走三步向导）
  open: boolean;
  onOpenChange: (o: boolean) => void;
  onSaved: (id: string) => void;
  // 独立提示词上限，由后端经 /llm/profiles 下发；0 = 未知，此时不做客户端预校验，
  // 保存失败直接显示后端的报错文案（文案里的数字同样来自后端常量）。
  promptMaxRunes?: number;
}) {
  const isNew = !profile;
  const confirm = useConfirm();
  // ── 向导状态（仅新建） ──
  const [step, setStep] = React.useState(1);
  const [presets, setPresets] = React.useState<LLMPreset[]>([]);
  const [presetId, setPresetId] = React.useState("");
  const [presetSearch, setPresetSearch] = React.useState("");
  const [presetCategory, setPresetCategory] = React.useState<"all" | string>("all");
  // ── 核心字段 ──
  const [name, setName] = React.useState("");
  const [format, setFormat] = React.useState<"anthropic" | "openai" | "openai-responses">("anthropic");
  const [model, setModel] = React.useState("");
  const [baseUrl, setBaseUrl] = React.useState("");
  const [proxy, setProxy] = React.useState("");
  const [apiKey, setApiKey] = React.useState("");
  const [keyHint, setKeyHint] = React.useState("");
  const [cw, setCw] = React.useState("0"); // 上下文窗口(K tokens)
  const [cwTouched, setCwTouched] = React.useState(false);
  const [mtfTouched, setMtfTouched] = React.useState(false);
  const [maxTokensTouched, setMaxTokensTouched] = React.useState(false); // 用户手动改过就不再被自动推断覆盖
  const [presetIdStore, setPresetIdStore] = React.useState("");
  // ── 高级字段（两种模式共用） ──
  const [rps, setRps] = React.useState("0");
  const [rpm, setRpm] = React.useState("0");
  const [thinkingType, setThinkingType] = React.useState(NONE);
  const [effort, setEffort] = React.useState(NONE);
  const [priority, setPriority] = React.useState("0");
  const [poolExclude, setPoolExclude] = React.useState(false);
  const [streaming, setStreaming] = React.useState(true);
  const [maxTokens, setMaxTokens] = React.useState("0");
  const [maxTokensField, setMaxTokensField] = React.useState(NONE);
  const [sessionHeaderKey, setSessionHeaderKey] = React.useState("");
  const [userAgent, setUserAgent] = React.useState("");
  const [stripHistoryThinking, setStripHistoryThinking] = React.useState(false);
  const [retry, setRetry] = React.useState<LLMRetryOverride>(ZERO_OVERRIDE);
  // 视觉：三态 + 本地「测试视觉」结果 + 模型元数据推断（自动档即时结论）。
  const [visionMode, setVisionMode] = React.useState(NONE);
  const [modelVision, setModelVision] = React.useState<{ vision: boolean; source: string } | null>(null);
  const [probeVerdict, setProbeVerdict] = React.useState<{ ok: boolean; reply?: string } | null>(null);
  const [probing, setProbing] = React.useState(false);
  // Base URL 失焦提示 + 协议建议（本地归一，不发网络请求）。
  const [urlHint, setUrlHint] = React.useState<LLMURLHint | null>(null);
  const [advOpen, setAdvOpen] = React.useState(false);
  // ── 独立提示词（本配置） ──
  const [prompt, setPrompt] = React.useState("");
  const [promptMode, setPromptMode] = React.useState("prepend");
  const [promptApplyInherited, setPromptApplyInherited] = React.useState(false);
  const [promptOpen, setPromptOpen] = React.useState(false);
  const [boundAgents, setBoundAgents] = React.useState<string[]>([]);
  // 「影响面」是否已知：loading / error 时一律不能把它当成 0。
  const [agentsLoad, setAgentsLoad] = React.useState<"loading" | "ready" | "error">("loading");
  // 未显式绑定本配置的 Agent：若本配置是全局激活且「继承时也生效」开着，
  // 它们的运行时选路会落到本配置，改默认提示词也会影响它们（P15/P24）。
  const [unboundAgents, setUnboundAgents] = React.useState<string[]>([]);
  // ── 模型列表 ──
  const [models, setModels] = React.useState<string[]>([]);
  const [modelsSource, setModelsSource] = React.useState<"" | "fetched" | "preset">("");
  const [loadingModels, setLoadingModels] = React.useState(false);
  const [modelsOpen, setModelsOpen] = React.useState(false);
  // ── 保存/测试 ──
  const [saveAndActivate, setSaveAndActivate] = React.useState(true);
  const [testing, setTesting] = React.useState(false);
  const [saving, setSaving] = React.useState(false);
  const [showKey, setShowKey] = React.useState(false);
  // ── 草稿关闭确认 ──
  const [confirmClose, setConfirmClose] = React.useState(false);
  const initialRef = React.useRef("");

  const profileId = profile ? Number(profile.id) : undefined;
  const uaPresetValue = UA_PRESETS.find((p) => p.ua === userAgent)?.value ?? CUSTOM_UA;
  const activePreset = presets.find((p) => p.id === presetId);

  const coreSnapshot = () =>
    JSON.stringify({
      name,
      format,
      model,
      baseUrl,
      proxy,
      apiKey,
      cw,
      rps,
      rpm,
      thinkingType,
      effort,
      priority,
      poolExclude,
      streaming,
      maxTokens,
      maxTokensField,
      sessionHeaderKey,
      userAgent,
      stripHistoryThinking,
      retry,
      presetId: presetIdStore,
      prompt,
      promptMode,
      promptApplyInherited,
      visionMode,
    });
  const dirty = open && coreSnapshot() !== initialRef.current;
  // 与后端同一口径：先 CRLF→LF、去尾部空白，再按码点计数。否则行尾多打一个空格
  // 就会让前端提前拦下一个后端本可接受的提示词。
  const promptNormalized = prompt.replace(/\r\n/g, "\n").replace(/[ \t\r\n]+$/, "");
  const promptChars = Array.from(promptNormalized).length;
  const promptTooLong = promptMaxRunes > 0 && promptChars > promptMaxRunes;

  // ── 默认提示词的影响面（保存确认与常驻标签共用）──
  // 显式绑定的 Agent 总受影响；本配置是全局激活且继承开关打开时，未绑定的
  // Agent 也会在运行时落到本配置。已经用 (Agent × 本配置) 覆盖/关闭的 Agent
  // 不受默认层改动影响，单独列出，避免「影响了谁」被高估。
  const promptOverrideRefs = profile?.prompt_overrides ?? [];
  const overriddenAgents = new Set(promptOverrideRefs.map((r) => r.agent_key));
  const inheritors = profile?.is_default && promptApplyInherited ? unboundAgents : [];
  const defaultAffected = Array.from(new Set([...boundAgents, ...inheritors]))
    .filter((k) => !overriddenAgents.has(k))
    .sort();
  const agentListText = (list: string[], max = 8) =>
    list.length > max
      ? tfNow("llm.i030", "{join} 等 {length} 个", { join: list.slice(0, max).join("、"), length: list.length })
      : list.join("、");
  const promptChanged =
    !isNew &&
    !!profile &&
    ((profile.prompt ?? "") !== prompt ||
      (profile.prompt_mode ?? "") !== (prompt.trim() ? promptMode : "") ||
      !!profile.prompt_apply_inherited !== (prompt.trim() ? promptApplyInherited : false));

  // 每次打开重灌表单；新建重置向导到第 1 步并拉预设。
  React.useEffect(() => {
    if (!open) return;
    const p = profile;
    setName(p?.name ?? "");
    setFormat(p?.format === "openai" || p?.format === "openai-responses" ? p.format : "anthropic");
    setModel(p?.model ?? "");
    setBaseUrl(p?.base_url ?? "");
    setProxy(p?.proxy ?? "");
    setCw(String(p?.context_window_k ?? 0));
    setCwTouched(false);
    setPresetIdStore(p?.preset_id ?? "");
    setPresetId(p?.preset_id ?? "");
    setRps(String(p?.rate_per_second ?? 0));
    setRpm(String(p?.rate_per_minute ?? 0));
    setThinkingType(fromStore(p?.thinking_type));
    setEffort(fromStore(p?.reasoning_effort));
    setPriority(String(p?.priority ?? 0));
    setPoolExclude(p?.pool_exclude ?? false);
    setStreaming(p?.streaming ?? true);
    setMaxTokens(String(p?.max_tokens ?? 0));
    setMaxTokensTouched(false);
    setMaxTokensField(fromStore(p?.max_tokens_field));
    setMtfTouched(false);
    setSessionHeaderKey(p?.session_header_key ?? "");
    setUserAgent(p?.user_agent ?? "");
    setStripHistoryThinking(p?.strip_history_thinking ?? false);
    setRetry(p?.retry ?? ZERO_OVERRIDE);
    setVisionMode(fromStore(p?.vision_mode));
    setModelVision(null);
    setProbeVerdict(null);
    setUrlHint(null);
    setApiKey("");
    setKeyHint(p?.api_key_hint ?? "");
    setPrompt(p?.prompt ?? "");
    setPromptMode(p?.prompt_mode || "prepend");
    setPromptApplyInherited(!!p?.prompt_apply_inherited);
    setPromptOpen(!!p?.prompt?.trim());
    setBoundAgents([]);
    setUnboundAgents([]);
    // Agent 列表是「影响面」的唯一来源：没取到时不能当作 0，否则确认框会被跳过，
    // 而实际写入会影响全部继承者。
    setAgentsLoad("loading");
    if (p) {
      const pid = Number(p.id);
      api
        .agents()
        .then((as) => {
          setBoundAgents(as.filter((a) => a.llm_profile_id === pid).map((a) => a.key));
          setUnboundAgents(as.filter((a) => a.llm_profile_id !== pid).map((a) => a.key));
          setAgentsLoad("ready");
        })
        .catch(() => setAgentsLoad("error"));
    }
    setModels([]);
    setModelsSource("");
    setModelsOpen(false);
    setSaveAndActivate(true);
    setStep(1);
    setPresetSearch("");
    setAdvOpen(false);
    // 状态批量更新后落定初始快照（dirty 检测基线）
    const t = setTimeout(() => {
      initialRef.current = coreSnapshot();
    }, 0);
    return () => clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, profile]);

  // 新建模式拉预设清单
  React.useEffect(() => {
    if (!open || !isNew) return;
    api
      .llmPresets()
      .then((r) => setPresets(r.presets ?? []))
      .catch(() => toast.error(tfNow("llm.i031", "厂商预设加载失败：可直接选「自定义中转站」手动填写")));
  }, [open, isNew]);

  const handleClose = (o: boolean) => {
    if (!o && dirty) {
      setConfirmClose(true); // 有未保存草稿：先确认
      return;
    }
    onOpenChange(o);
  };

  // ── 模型列表：在线拉取，失败回退厂商预设清单（one-api 教训：预置+在线结合） ──
  async function loadModels() {
    if (loadingModels) return;
    setLoadingModels(true);
    setModels([]);
    setModelsSource("");
    try {
      const r = await api.fetchLLMModels(format, baseUrl, apiKey, proxy, profileId, userAgent.trim());
      if (r.ok && r.models && r.models.length > 0) {
        setModels(r.models);
        setModelsSource("fetched");
        setModelsOpen(true);
        toast.success(tfNow("llm.i032", "已加载 {length} 个模型", { length: r.models.length }));
      } else {
        fallbackModels(r.error ?? tfNow("llm.i033", "未获取到模型"));
      }
    } catch (e) {
      fallbackModels((e as Error).message);
    } finally {
      setLoadingModels(false);
    }
  }
  function fallbackModels(reason: string) {
    const pm = activePreset?.models.map((m) => m.id) ?? [];
    if (pm.length > 0) {
      setModels(pm);
      setModelsSource("preset");
      setModelsOpen(true);
      toast.warning(tfNow("llm.i034", "在线拉取失败（{reason}），已显示预置模型；也可直接手填", { reason: reason }));
    } else {
      toast.error(tfNow("llm.i035", "加载模型失败：{reason}；可直接手填模型名", { reason: reason }));
    }
  }

  // 模型参数自动补全：手填与列表选择共用；只填空值，不覆盖用户手改。
  // 后端 /llm/model-meta 返回厂商知识层能确定的默认（context / 输出上限 /
  // max_completion_tokens 字段名 / Anthropic max_tokens）。
  async function inferModelMeta(m: string, fmt: string = format) {
    const id = m.trim();
    if (!id) return;
    try {
      const meta = await api.llmModelMeta(id, fmt);
      if (!cwTouched && meta.context_k > 0) setCw(String(meta.context_k));
      if (!maxTokensTouched && (meta.max_tokens ?? 0) > 0) {
        setMaxTokens((prev) => (Number(prev) > 0 ? prev : String(meta.max_tokens)));
      }
      if (!mtfTouched && fmt === "openai" && meta.max_tokens_field) {
        setMaxTokensField(fromStore(meta.max_tokens_field));
      }
      // 视觉：自动档的真实结论（预设/模型名/默认），配置页立即显示，不用等保存
      setModelVision({ vision: !!meta.vision, source: meta.vision_source ?? "default" });
    } catch {
      /* 推断失败静默：不影响手填 */
    }
  }

  async function pickModel(m: string) {
    setModel(m);
    setModelsOpen(false);
    void inferModelMeta(m);
    // 模型级参数覆盖（预设条目自带的推荐参数）：只在用户没手改时应用。
    const me = activePreset?.models.find((mm) => mm.id.toLowerCase() === m.toLowerCase());
    if (me) {
      if (!cwTouched && me.context_k > 0) setCw(String(me.context_k));
      if (!maxTokensTouched && me.max_tokens) setMaxTokens(String(me.max_tokens));
      if (!mtfTouched && me.max_tokens_field) setMaxTokensField(fromStore(me.max_tokens_field));
      if (me.thinking_type) setThinkingType(fromStore(me.thinking_type));
      if (me.reasoning_effort) setEffort(fromStore(me.reasoning_effort));
      if (me.user_agent) setUserAgent(me.user_agent);
    }
  }

  // Base URL 失焦：归一 + 协议建议；确定性修正直接写回输入框（无歧义）。
  async function handleBaseUrlBlur() {
    const raw = baseUrl.trim();
    if (!raw) {
      setUrlHint(null);
      return;
    }
    try {
      const h = await api.llmURLHint(format, raw, model.trim());
      setUrlHint(h);
      if (h.changed && h.confident && h.normalized && h.normalized !== raw) {
        setBaseUrl(h.normalized);
        toast.info(tfNow("llm.i036", "已自动补全 Base URL：{normalized}", { normalized: h.normalized }));
      }
    } catch {
      /* 提示失败不影响手填 */
    }
  }

  // 协议建议需用户确认：不自动切换（会连带改变请求头与请求体形状）。
  function applyProtocolSuggestion() {
    if (!urlHint?.suggested_format) return;
    setFormat(urlHint.suggested_format);
    if (urlHint.suggested_base_url) setBaseUrl(urlHint.suggested_base_url);
    setUrlHint(null);
    toast.success(tfNow("llm.i037", "已切换协议与地址（尚未保存，请点保存）"));
  }

  // 测试连接改为「探测」：先拉模型列表筛候选，再用最可能的两组做真实推理；
  // 探测到可用组合（协议/地址不同）时直接写回表单——用户不用自己猜地址。
  async function testConnection() {
    if (testing) return;
    if (!model.trim()) {
      toast.error(tfNow("llm.i038", "先填写模型名再测试"));
      return;
    }
    setTesting(true);
    try {
      const r = await api.llmProbe(
        format,
        model,
        baseUrl,
        apiKey,
        proxy,
        toStore(thinkingType),
        toStore(effort),
        profileId,
        streaming,
        sessionHeaderKey.trim(),
        userAgent.trim(),
        stripHistoryThinking,
      );
      if (r.ok && r.best?.base_url) {
        const corrected =
          baseUrl.trim().length > 0 && (r.best.base_url !== baseUrl.trim() || r.best.provider !== format);
        if (corrected) {
          setFormat(r.best.provider as typeof format);
          setBaseUrl(r.best.base_url);
          setUrlHint(null);
        }
        toast.success(
          tfNow("llm.i039", "连接成功 · {latencyMs}ms{corrected}", {
            latencyMs: r.best.latency_ms || "?",
            corrected: corrected ? tfNow("llm.i040", " · 已按探测结果补全地址") : "",
          }),
          { description: r.best.reply ? tfNow("llm.i041", "回复：{reply}", { reply: r.best.reply }) : undefined },
        );
      } else {
        const first = r.attempts.find((a) => !a.ok);
        const detail = r.attempts
          .slice(0, 4)
          .map((a) =>
            tfNow("llm.i042", "{provider} {baseUrl} · {stage}: {errorClass}", {
              provider: a.provider,
              baseUrl: a.base_url,
              stage: a.stage,
              errorClass: a.ok ? "ok" : a.error || a.error_class || tfNow("tasks.failed", "失败"),
            }),
          )
          .join("\n");
        toast.error(
          tfNow("llm.i043", "连接失败：{errorClass}", {
            errorClass: first?.error || first?.error_class || tfNow("llm.i044", "未找到可用组合"),
          }),
          {
            description: detail || undefined,
            duration: 12000,
          },
        );
      }
    } catch (e) {
      toast.error(tfNow("llm.i045", "测试出错：{message}", { message: humanizeTestError((e as Error).message) }), {
        duration: 10000,
      });
    } finally {
      setTesting(false);
    }
  }

  // ── 保存：落库（+激活）→ 连通分诊 → 真实推理；失败不阻止保存但讲人话 ──
  async function save(andActivate: boolean) {
    if (!name.trim() || !model.trim()) {
      toast.error(tfNow("llm.i053", "请填写名称与模型"));
      return;
    }
    if (promptTooLong) {
      toast.error(
        tfNow("llm.i054", "独立提示词过长（上限 {promptmaxrunes} 字符）", { promptmaxrunes: promptMaxRunes }),
      );
      return;
    }
    // 默认层不是「本 Agent 的提示词」：保存会同时改变所有继承本配置的 Agent。
    // 在写入前把影响面点名，避免链页/配置页各自以为只改了自己那一份。
    // 影响面未知（Agent 列表未取到）时拒绝保存：静默按 0 处理会让这次写入不受任何提示。
    if (promptChanged && agentsLoad !== "ready") {
      toast.error(tfNow("llm.i055", "无法确认这条默认提示词会影响哪些 Agent（Agent 列表未取到），请稍后重试"));
      return;
    }
    if (promptChanged && defaultAffected.length > 0) {
      const ok = await confirm({
        title: tfNow("llm.i056", "改写默认独立提示词？"),
        description:
          tfNow("llm.i057", "这会改写配置「{name}」的默认独立提示词，作用于 {length} 个 Agent：{affected}。", {
            name: name.trim(),
            length: defaultAffected.length,
            affected: agentListText(defaultAffected),
          }) +
          (overriddenAgents.size > 0
            ? tfNow(
                "llm.i058",
                "\\n\\n另有 {size} 个 Agent 已用 (Agent × 本配置) 覆盖或关闭，不受本次改动影响：{sort}。",
                { size: overriddenAgents.size, sort: agentListText([...overriddenAgents].sort(), 6) },
              )
            : "") +
          tfNow("llm.i059", "\n\n默认层对所有继承本配置的 Agent 生效；只想改某一个 Agent，请到全链路页编辑它的覆盖。"),
        confirmText: tfNow("llm.i060", "继续保存"),
        wide: true,
      });
      if (!ok) return;
    }
    if (saving) return;
    setSaving(true);
    try {
      const saved = await api.saveLLMProfile({
        ...(profile ? { id: Number(profile.id) } : {}),
        name: name.trim(),
        format,
        model: model.trim(),
        base_url: baseUrl.trim(),
        proxy: proxy.trim(),
        api_key: apiKey,
        rate_per_second: Number(rps) || 0,
        rate_per_minute: Number(rpm) || 0,
        context_window_k: Number(cw) || 0,
        thinking_type: toStore(thinkingType),
        reasoning_effort: toStore(effort),
        priority: Number(priority) || 0,
        pool_exclude: poolExclude,
        streaming,
        max_tokens: Math.max(0, Number(maxTokens) || 0),
        // 字段名开关只对 openai(Chat Completions) 有意义，其它格式一律回落默认；
        // 后端会再做一次同样的归一化，这里只是别让 UI 送出自相矛盾的值。
        max_tokens_field: format === "openai" ? toStore(maxTokensField) : "",
        session_header_key: sessionHeaderKey.trim(),
        user_agent: userAgent.trim(),
        strip_history_thinking: stripHistoryThinking,
        retry,
        preset_id: presetIdStore,
        prompt,
        prompt_mode: prompt.trim() ? promptMode : "",
        prompt_apply_inherited: prompt.trim() ? promptApplyInherited : false,
        vision_mode: toStore(visionMode) as "" | "on" | "off",
      });
      const id = saved.id;
      // 保存时后端可能已把地址归一（完整端点去后缀、补 /v1、去多余 /v1）：
      // 用回传值刷新输入框，避免用户以为没生效。
      if (saved.base_url) {
        setBaseUrl(saved.base_url);
        if (saved.note) toast.info(tfNow("llm.i061", "保存时已修正 Base URL：{note}", { note: saved.note }));
      }
      if (andActivate && isNew) {
        try {
          await api.activateLLMProfile(String(id));
        } catch (e) {
          toast.error(
            tfNow("llm.i062", "已保存但激活失败：{message}；可在卡片上「设为激活」", { message: (e as Error).message }),
          );
        }
      }
      toast.success(
        isNew
          ? andActivate
            ? tfNow("llm.i063", "已新建并激活：{trim}", { trim: name.trim() })
            : tfNow("llm.i064", "已新建：{trim}（在卡片上「设为激活」以启用）", { trim: name.trim() })
          : profile?.is_default
            ? tfNow("llm.i065", "已保存，激活配置即时生效，无需重启")
            : tfNow("common.saved", "已保存"),
      );
      // 保存成功 ≠ 跑得通：用探测接口做最终验收（失败不阻止——配置已生效）。
      // 探测到可用的协议/地址组合时再保存一次修正值，避免「保存成功、跑起来失败」。
      // 用保存后回传的归一地址，避免闭包里还是旧值。
      const effectiveBase = saved.base_url || baseUrl.trim();
      const pid = profile ? profileId : Number(id);
      try {
        const probe = await api.llmProbe(
          format,
          model.trim(),
          effectiveBase,
          apiKey,
          proxy.trim(),
          toStore(thinkingType),
          toStore(effort),
          pid,
          streaming,
          sessionHeaderKey.trim(),
          userAgent.trim(),
          stripHistoryThinking,
        );
        if (!probe.ok) {
          const first = probe.attempts.find((a) => !a.ok);
          toast.warning(
            tfNow("llm.i066", "已保存，但连通探测未通过：{errorClass}", {
              errorClass: first?.error || first?.error_class || tfNow("llm.i044", "未找到可用组合"),
            }),
            {
              duration: 12000,
            },
          );
        } else if (
          probe.suggestion &&
          effectiveBase.length > 0 &&
          (probe.suggestion.provider !== format || probe.suggestion.base_url !== effectiveBase)
        ) {
          try {
            await api.saveLLMProfile({
              id,
              name: name.trim(),
              format: probe.suggestion.provider,
              model: model.trim(),
              base_url: probe.suggestion.base_url,
              proxy: proxy.trim(),
              api_key: "",
              rate_per_second: Number(rps) || 0,
              rate_per_minute: Number(rpm) || 0,
              context_window_k: Number(cw) || 0,
              thinking_type: toStore(thinkingType),
              reasoning_effort: toStore(effort),
              priority: Number(priority) || 0,
              pool_exclude: poolExclude,
              streaming,
              max_tokens: Math.max(0, Number(maxTokens) || 0),
              max_tokens_field: probe.suggestion.provider === "openai" ? toStore(maxTokensField) : "",
              session_header_key: sessionHeaderKey.trim(),
              user_agent: userAgent.trim(),
              strip_history_thinking: stripHistoryThinking,
              retry,
              preset_id: presetIdStore,
              prompt,
              prompt_mode: prompt.trim() ? promptMode : "",
              prompt_apply_inherited: prompt.trim() ? promptApplyInherited : false,
              vision_mode: toStore(visionMode) as "" | "on" | "off",
            });
            setFormat(probe.suggestion.provider as typeof format);
            setBaseUrl(probe.suggestion.base_url);
            toast.success(tfNow("llm.i067", "已自动修正为可用地址：{baseUrl}", { baseUrl: probe.suggestion.base_url }));
          } catch {
            toast.warning(tfNow("llm.i068", "探测到可用地址，但自动修正保存失败；请重开配置手动修改"));
          }
        }
      } catch {
        // 验证请求本身失败不该掩盖「保存成功」——配置已生效。
      }
      onSaved(String(id));
      onOpenChange(false);
    } catch (e) {
      toast.error(tfNow("findings.i050", "保存失败：{message}", { message: (e as Error).message }));
    } finally {
      setSaving(false);
    }
  }

  // ── 向导第 1 步：厂商卡片过滤 ──
  const presetCategories = React.useMemo(() => {
    const seen: { key: string; label: string }[] = [];
    for (const p of presets) {
      if (!seen.some((c) => c.key === p.category))
        seen.push({ key: p.category, label: CATEGORY_LABELS[p.category] ?? p.category });
    }
    return seen;
  }, [presets]);
  const filteredPresets = presets.filter((p) => {
    if (presetCategory !== "all" && p.category !== presetCategory) return false;
    const q = presetSearch.trim().toLowerCase();
    if (!q) return true;
    return p.name.toLowerCase().includes(q) || p.base_url.toLowerCase().includes(q) || p.id.includes(q);
  });
  function pickPreset(p: LLMPreset) {
    setPresetId(p.id);
    setPresetIdStore(p.id);
    setFormat(p.format);
    setBaseUrl(p.base_url);
    // 差异化 profile 参数预置（v0.4.93）：会话头/UA/上限字段名随预设带入，
    // 「填 Key 即可用」——用户不必进高级设置手动配。
    setSessionHeaderKey(p.session_header_key ?? "");
    setUserAgent(p.user_agent ?? "");
    setStripHistoryThinking(p.strip_history_thinking ?? false);
    setMaxTokensField(p.max_tokens_field ? fromStore(p.max_tokens_field) : NONE);
    setMtfTouched(false);
    setMaxTokens(p.max_tokens ? String(p.max_tokens) : "");
    setMaxTokensTouched(false);
    setThinkingType(fromStore(p.thinking_type));
    if (p.context_window_k) setCw(String(p.context_window_k)); // 压缩窗口预填（实测更优档位随预设带入）
    setEffort(fromStore(p.reasoning_effort));
    // 名称自动带出（当前没起名或起的正是某预设名时才覆盖）
    if (!name.trim() || presets.some((x) => x.name === name.trim())) setName(p.name);
    setModels([]); // 换厂商后旧列表失效
    setModelsSource("");
  }

  const nameInvalid = !name.trim();
  const modelInvalid = !model.trim() && (!isNew || step >= 3);

  // ── 共享渲染片段 ──
  const nameField = (
    <div className="grid gap-2">
      <Label htmlFor="p-name">
        {tfNow("tasks.table.name", "名称")} <span className="text-destructive">*</span>
      </Label>
      <Input
        id="p-name"
        placeholder={tfNow("llm.i069", "例如：OpenAI 生产 / OpenCode 主力")}
        value={name}
        onChange={(e) => setName(e.target.value)}
        className={cn(nameInvalid && "border-destructive")}
      />
    </div>
  );

  const modelField = (
    <div className="grid gap-2">
      <Label htmlFor="p-model">
        {tfNow("tasks.i110", "模型")} <span className="text-destructive">*</span>
      </Label>
      <div className="flex gap-2">
        <Input
          id="p-model"
          className={cn("font-mono", modelInvalid && "border-destructive")}
          placeholder={tfNow("llm.i070", "从列表选择或手填模型 ID")}
          value={model}
          onChange={(e) => setModel(e.target.value)}
          // 手填也要补全参数（context / 输出上限 / 字段名），只填空值。
          onBlur={() => void inferModelMeta(model)}
        />
        {/* modal: Popover 内容被 portal 到 <body>，在 Sheet 滚动锁之外，
            不加 modal 列表能渲染却滚不动。modal 让它自己持有最上层滚动锁。 */}
        <Popover open={modelsOpen} onOpenChange={setModelsOpen} modal>
          <PopoverTrigger asChild>
            <Button
              type="button"
              variant="outline"
              size="sm"
              className="shrink-0 whitespace-nowrap"
              disabled={loadingModels}
              onClick={loadModels}
              title={tfNow("llm.i071", "在线拉取可用模型；失败时回退厂商预置清单")}
            >
              {loadingModels ? <Loader2Icon className="animate-spin" /> : <RefreshCwIcon />}
              {modelsSource === "preset" ? tfNow("llm.i072", "预置") : tfNow("llm.i073", "拉取模型")}
            </Button>
          </PopoverTrigger>
          {models.length > 0 && (
            <PopoverContent className="max-h-72 w-72 gap-0 overflow-y-auto overscroll-contain p-1" align="end">
              {modelsSource === "preset" && (
                <p className="px-2 py-1 text-muted-foreground text-[11px]">
                  {tfNow("llm.i074", "在线拉取不可用，以下为厂商预置清单")}
                </p>
              )}
              {models.map((m) => (
                <button
                  key={m}
                  type="button"
                  className="w-full shrink-0 rounded-md px-2 py-1.5 text-left font-mono text-xs hover:bg-accent hover:text-accent-foreground"
                  onClick={() => void pickModel(m)}
                >
                  {m}
                </button>
              ))}
            </PopoverContent>
          )}
        </Popover>
      </div>
    </div>
  );

  const baseUrlField = (
    <div className="grid gap-2">
      <Label htmlFor="p-base-url">
        Base URL{isNew && presetId === "custom-relay" ? <span className="text-destructive"> *</span> : ""}
      </Label>
      <Input
        id="p-base-url"
        className="font-mono"
        placeholder={tfNow("llm.i075", "https://api.openai.com/v1（以厂商文档为准）")}
        value={baseUrl}
        onChange={(e) => {
          setBaseUrl(e.target.value);
          setUrlHint(null);
        }}
        // 失焦即做本地归一：完整端点去后缀 / 补版本段等确定性修正直接写回。
        onBlur={() => void handleBaseUrlBlur()}
      />
      {urlHint?.note && (
        <p className="text-muted-foreground text-xs">
          {urlHint.note}
          {urlHint.changed && !urlHint.confident && tfNow("llm.i076", "（未自动改写，请自行确认）")}
        </p>
      )}
      {urlHint?.suggested_format && urlHint.suggested_format !== format && (
        <p className="flex flex-wrap items-center gap-1 text-amber-600 text-xs dark:text-amber-400">
          {tfNow("llm.i320", "建议改用")} {FORMAT_LABELS[urlHint.suggested_format] ?? urlHint.suggested_format}
          {urlHint.protocol_reason ? `（${urlHint.protocol_reason}）` : ""}
          <Button type="button" variant="link" size="sm" className="h-auto p-0" onClick={applyProtocolSuggestion}>
            {tfNow("llm.i321", "应用建议")}
          </Button>
        </p>
      )}
      {activePreset?.format === "anthropic" && (
        <p className="text-muted-foreground text-xs">
          {tfNow("llm.i077", "该厂商走 Anthropic 协议（x-api-key 头），地址已按官方端点带出。")}
        </p>
      )}
    </div>
  );

  const proxyField = (
    <div className="grid gap-2">
      <Label htmlFor="p-proxy">{tfNow("llm.i078", "代理（可选）")}</Label>
      <Input
        id="p-proxy"
        className="font-mono"
        placeholder="socks5://user:pass@127.0.0.1:1080 · http://127.0.0.1:8080"
        value={proxy}
        onChange={(e) => setProxy(e.target.value)}
      />
      <p className="text-muted-foreground text-xs">
        {tfNow("llm.i322", "仅 LLM 出站请求走此代理，支持 http/https/socks5，可带账号密码（密码含特殊字符需 URL 编码）；留空表示直连。")}
      </p>
    </div>
  );

  const keyField = (
    <div className="grid gap-2">
      <Label htmlFor="p-key">
        API Key
        {isNew ? (
          <span className="text-destructive"> *</span>
        ) : (
          <span className="text-muted-foreground text-xs">{tfNow("llm.i079", "（留空 = 保持不变）")}</span>
        )}
      </Label>
      <div className="relative">
        <Input
          id="p-key"
          type={showKey ? "text" : "password"}
          autoComplete="off"
          placeholder={
            isNew
              ? tfNow("llm.i080", "粘贴厂商控制台的 Key")
              : keyHint
                ? tfNow("llm.i081", "已存 Key（{keyhint}），留空保持不变", { keyhint: keyHint })
                : tfNow("llm.i082", "粘贴 Key")
          }
          value={apiKey}
          onChange={(e) => setApiKey(e.target.value)}
          className="pr-10"
        />
        <button
          type="button"
          onClick={() => setShowKey(!showKey)}
          className="absolute top-1/2 right-2.5 -translate-y-1/2 text-muted-foreground transition-colors hover:text-foreground"
          aria-label={showKey ? tfNow("llm.i083", "隐藏 Key") : tfNow("llm.i084", "显示 Key")}
          title={showKey ? tfNow("llm.i083", "隐藏 Key") : tfNow("llm.i084", "显示 Key")}
        >
          {showKey ? <EyeOffIcon className="size-4" /> : <EyeIcon className="size-4" />}
        </button>
      </div>
      {activePreset?.auth_note && <p className="text-muted-foreground text-xs">{activePreset.auth_note}</p>}
    </div>
  );

  const cwField = (() => {
    const k = Number(cw) || 0;
    const metaKnown = activePreset?.models.find((m) => m.id.toLowerCase() === model.trim().toLowerCase());
    const hint = cwTouched
      ? tfNow("llm.i085", "手动填写的窗口值。")
      : k > 0
        ? tfNow("llm.i086", "自动识别：约 {k}K tokens{metaknown}，可手动覆盖。", {
            k: k,
            metaknown: metaKnown ? tfNow("llm.i087", "（厂商预设）") : tfNow("llm.i088", "（模型元数据）"),
          })
        : tfNow("llm.i089", "未识别该模型的窗口：留空按默认处理，建议从厂商文档查到后填入精确值。");
    return (
      <div className="grid gap-2">
        <Label htmlFor="p-cw">{tfNow("llm.i090", "上下文窗口（K tokens，可选）")}</Label>
        <Input
          id="p-cw"
          inputMode="numeric"
          placeholder={tfNow("llm.i091", "如 200 / 128")}
          value={cw === "0" ? "" : cw}
          onChange={(e) => {
            setCw(e.target.value.replace(/[^0-9]/g, ""));
            setCwTouched(true);
          }}
        />
        <p className="flex items-start gap-1.5 rounded-md bg-muted/50 px-2 py-1.5 text-muted-foreground text-xs">
          <SparklesIcon className="mt-0.5 size-3 shrink-0 text-primary" />
          <span>{hint}</span>
        </p>
      </div>
    );
  })();

  // 独立提示词：只在该配置被显式绑定（或开启继承时也生效）时进入 Agent 的 system prompt。
  const promptSection = (
    <Collapsible open={promptOpen} onOpenChange={setPromptOpen} className="rounded-lg border">
      <CollapsibleTrigger className="group flex w-full items-center gap-2 px-3 py-2 text-sm font-medium">
        {tfNow("llm.i327", "独立提示词（装载到 Agent 时生效）")}
        <span className="ml-auto text-muted-foreground text-xs">
          {prompt.trim()
            ? tfNow("llm.i100", "已设置 · {promptchars} 字符", { promptchars: promptChars })
            : tfNow("llm.i101", "未设置")}
        </span>
        <ChevronDownIcon className="size-4 text-muted-foreground transition-transform group-data-[state=open]:rotate-180" />
      </CollapsibleTrigger>
      <CollapsibleContent className="grid gap-3 border-t px-3 py-3">
        <p className="text-muted-foreground text-xs leading-relaxed">
          {tfNow("llm.i328", "独立提示词分两层：这里编辑")}<b>{tfNow("llm.i102", "配置默认")}</b>{tfNow("llm.i329", "；单个 Agent 可在「全链路」页用 (Agent ×本配置)")} <b>{tfNow("llm.i103", "覆盖或关闭")}</b>
          {tfNow("llm.i104", "，覆盖永远优先、不受下方开关限制。默认层只在本配置被")}
          <b>{tfNow("llm.i105", "显式绑定")}</b>{tfNow("llm.i330", "时总生效； 任务链/全局选路要开启下方「继承时也生效」才会注入。留空 =不追加。")}
        </p>
        <p className="rounded-md border bg-muted/20 px-2 py-1.5 text-muted-foreground text-xs leading-relaxed">
          {agentsLoad === "ready" ? (
            <>
              {tfNow("llm.i331", "本默认作用于")} <b>{defaultAffected.length}</b> {tfNow("llm.i332", "个 Agent：")}
              {defaultAffected.length > 0 ? agentListText(defaultAffected, 10) : tfNow("llm.i106", "（无）")}
            </>
          ) : (
            <>
              {tfNow("llm.i107", "本默认的作用面未知：Agent 列表未取到。")}
              <b>{tfNow("llm.i108", "此时保存会被拒绝")}</b>
              {tfNow("llm.i109", "，请稍后重试。")}
            </>
          )}
          {overriddenAgents.size > 0 && (
            <>
              {tfNow("llm.i333", "；另有")} {overriddenAgents.size} {tfNow("llm.i334", "个 Agent 已用 (Agent × 本配置) 覆盖或关闭，不受默认改动影响：")}
              {agentListText([...overriddenAgents].sort(), 6)}
            </>
          )}
          。
          {!profile?.is_default &&
            tfNow(
              "llm.i110",
              "本配置当前不是全局激活；未绑定 Agent 的静态选路不落到它（运行时任务链 / 会话 pin 仍可能选中本配置）。",
            )}
        </p>
        <div className="grid gap-1.5">
          <Label htmlFor="p-prompt-mode" className="text-xs">
            {tfNow("llm.i111", "装配位置")}
          </Label>
          <Select value={promptMode} onValueChange={setPromptMode}>
            <SelectTrigger id="p-prompt-mode" className="h-8">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="prepend">{tfNow("llm.i112", "置于正文之前（prepend）")}</SelectItem>
              <SelectItem value="append">{tfNow("llm.i113", "追加到正文之后（append）")}</SelectItem>
              <SelectItem value="replace">{tfNow("llm.i114", "替换正文（replace）")}</SelectItem>
            </SelectContent>
          </Select>
          <p className="text-muted-foreground text-[11px]">
            {tfNow("llm.i335", "append 位于正文 + 技能索引之后、代码硬尾巴之前；replace 只替换正文，技能索引与代码硬尾巴仍保留。")}
          </p>
        </div>
        <Textarea
          id="p-prompt"
          className={cn("font-mono text-xs", promptTooLong && "border-destructive")}
          rows={8}
          value={prompt}
          onChange={(e) => setPrompt(e.target.value)}
          placeholder={tfNow("llm.i115", "留空则不追加独立提示词")}
        />
        <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
          <span className={cn("tabular-nums", promptTooLong ? "text-destructive" : "text-muted-foreground")}>
            {promptChars}
            {promptMaxRunes > 0 ? ` / ${promptMaxRunes}` : ""} {tfNow("llm.i336", "字符 · 约")} {Math.ceil(promptChars / 2)} {tfNow("llm.i337", "tokens（估算）")}
          </span>
          <span className="text-muted-foreground">{tfNow("llm.i338", "纯文本：")}{"{{.Now}}"} {tfNow("llm.i339", "等变量原样发送，不会被替换")}</span>
        </div>
        <div className="flex items-start gap-2 border-t pt-2">
          <Switch id="p-prompt-inherited" checked={promptApplyInherited} onCheckedChange={setPromptApplyInherited} />
          <div className="grid gap-0.5">
            <Label htmlFor="p-prompt-inherited" className="text-sm">
              {tfNow("llm.i116", "继承时也生效")}
            </Label>
            <span className="text-muted-foreground text-xs">
              {tfNow("llm.i340", "开启后，本配置作为全局默认或任务链激活项被选中时也注入；会话 pin 与 Agent 显式绑定始终生效。")}
            </span>
          </div>
        </div>
        {promptMode === "replace" && (
          <div className="rounded-md border border-amber-500/40 bg-amber-500/5 px-2 py-1.5 text-xs">
            {tfNow("llm.i341", "替换会移除所有使用该配置的 Agent 的现有正文（技能索引、代码硬尾巴仍保留）；已用 (Agent × 本配置)覆盖或关闭的 Agent 除外。")}
            {boundAgents.length > 0
              ? tfNow("llm.i117", "当前被 {length} 个 Agent 显式绑定：{boundagents}。", {
                  length: boundAgents.length,
                  boundagents: agentListText(boundAgents, 8),
                })
              : tfNow("llm.i118", "当前没有被 Agent 显式绑定。")}
          </div>
        )}
        <p className="text-muted-foreground text-[11px]">
          {tfNow("llm.i342", "当前被以下 Agent 显式绑定：")}
          {boundAgents.length > 0 ? agentListText(boundAgents, 12) : tfNow("llm.i106", "（无）")}
          {profile?.is_default
            ? promptApplyInherited
              ? tfNow("llm.i119", "；未绑定 Agent 会作为全局默认继承：{unboundagents}", {
                  unboundagents:
                    unboundAgents.length > 0 ? agentListText(unboundAgents, 10) : tfNow("llm.i106", "（无）"),
                })
              : tfNow("llm.i120", "；未绑定 Agent 不会继承（「继承时也生效」关闭）")
            : tfNow("llm.i121", "；本配置不是全局激活配置")}
          {tfNow("llm.i343", "；改动对下一轮运行生效。")}
        </p>
      </CollapsibleContent>
    </Collapsible>
  );

  // 反向引用：哪些 Agent 覆盖了本配置的思考强度（只读，帮助清理配置时不漏）。
  const effortRefsSection = profile?.effort_overrides?.length ? (
    <div className="rounded-lg border px-3 py-2">
      <p className="font-medium text-sm">{tfNow("llm.i122", "被以下 Agent 覆盖思考强度")}</p>
      <p className="mt-0.5 text-muted-foreground text-xs">
        {tfNow("llm.i344", "这些都是 (Agent, 本配置) 的独立 effort 覆盖，优先于本配置自身的reasoning_effort；只影响请求参数，不改变模型选择。")}
      </p>
      <div className="mt-2 grid gap-1">
        {profile.effort_overrides!.map((r) => (
          <div key={r.agent_key} className="flex flex-wrap items-center gap-2 text-xs">
            <span className="font-mono">{r.agent_key}</span>
            <span className="text-muted-foreground">effort → {r.reasoning_effort}</span>
            {r.updated_at && <span className="text-muted-foreground text-[10px]">{r.updated_at}</span>}
          </div>
        ))}
      </div>
    </div>
  ) : null;

  // 高级设置折叠区（极客参数都收进来；两模式共用）
  const advancedSection = (
    <Collapsible open={advOpen} onOpenChange={setAdvOpen} className="rounded-lg border">
      <CollapsibleTrigger className="group flex w-full items-center justify-between px-3 py-2 text-sm font-medium">
        {tfNow("llm.i345", "高级设置（限速 / 思考参数 / 轮询顺位 / 重试覆盖…）")}
        <ChevronDownIcon className="size-4 text-muted-foreground transition-transform group-data-[state=open]:rotate-180" />
      </CollapsibleTrigger>
      <CollapsibleContent className="grid gap-4 border-t px-3 py-3">
        <div className="grid gap-4 sm:grid-cols-2">
          <div className="grid gap-2">
            <Label htmlFor="p-rps">{tfNow("llm.i123", "每秒请求上限（0=不限）")}</Label>
            <Input id="p-rps" inputMode="decimal" value={rps} onChange={(e) => setRps(e.target.value)} />
          </div>
          <div className="grid gap-2">
            <Label htmlFor="p-rpm">{tfNow("llm.i124", "每分钟请求上限（0=不限）")}</Label>
            <Input id="p-rpm" inputMode="decimal" value={rpm} onChange={(e) => setRpm(e.target.value)} />
          </div>
        </div>

        <div className="grid gap-4 sm:grid-cols-2">
          <div className="grid gap-2">
            <Label htmlFor="p-thinking">{tfNow("llm.i125", "思考开关（thinking.type）")}</Label>
            <Select value={thinkingType} onValueChange={setThinkingType}>
              <SelectTrigger id="p-thinking">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {THINKING_TYPES.map((t) => (
                  <SelectItem key={t.value} value={t.value}>
                    {t.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div className="grid gap-2">
            <Label htmlFor="p-effort">{tfNow("llm.i126", "思考强度（reasoning_effort）")}</Label>
            <Select value={effort} onValueChange={setEffort}>
              <SelectTrigger id="p-effort">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {EFFORT_LEVELS.map((t) => (
                  <SelectItem key={t.value} value={t.value}>
                    {t.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
        </div>

        <div className="grid gap-4 sm:grid-cols-2">
          <div className="grid gap-2">
            <Label htmlFor="p-max-tokens">{tfNow("llm.i127", "单次回复输出上限（0=不发送）")}</Label>
            <Input
              id="p-max-tokens"
              inputMode="numeric"
              value={maxTokens}
              onChange={(e) => setMaxTokens(e.target.value)}
            />
          </div>
          <div className="grid gap-2">
            <Label htmlFor="p-mtf">{tfNow("llm.i128", "输出上限字段名（仅 OpenAI 协议）")}</Label>
            <Select
              value={maxTokensField}
              onValueChange={(v) => {
                setMaxTokensField(v);
                setMtfTouched(true);
              }}
              disabled={format !== "openai"}
            >
              <SelectTrigger id="p-mtf">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {MAX_TOKENS_FIELDS.map((t) => (
                  <SelectItem key={t.value} value={t.value}>
                    {t.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
            <p className="text-muted-foreground text-xs">{MAX_TOKENS_FIELD_HINTS[format] ?? ""}</p>
          </div>
        </div>

        <div className="flex items-center justify-between gap-4 rounded-md border px-3 py-2">
          <div>
            <Label htmlFor="p-streaming">{tfNow("llm.i129", "流式输出（SSE）")}</Label>
            <p className="text-muted-foreground text-xs">
              {tfNow("llm.i346", "开启=流式（可看实时进度）；关闭=非流式（整段返回，绕开部分网关不稳定的 SSE，代价是没有过程进度）。")}
            </p>
          </div>
          <Switch id="p-streaming" checked={streaming} onCheckedChange={setStreaming} />
        </div>

        <div className="grid gap-2">
          <Label htmlFor="p-session-header">{tfNow("llm.i130", "自定义会话头（可选）")}</Label>
          <Input
            id="p-session-header"
            className="font-mono"
            placeholder={tfNow("llm.i131", "如 x-session-id（留空=不发送）")}
            value={sessionHeaderKey}
            onChange={(e) => setSessionHeaderKey(e.target.value)}
          />
          <p className="text-muted-foreground text-xs">
            {tfNow("llm.i347", "填写后每次请求带该 HTTP 头，头值自动填为当前会话的 session id。用于按 session-id 做提示缓存 /粘性路由的网关；留空不发送。")}
          </p>
        </div>

        <div className="grid gap-2">
          <div className="flex items-center justify-between">
            <Label htmlFor="p-strip-thinking">{tfNow("llm.i132", "剥离历史 thinking（第三方兼容端点）")}</Label>
            <Switch id="p-strip-thinking" checked={stripHistoryThinking} onCheckedChange={setStripHistoryThinking} />
          </div>
          <p className="text-muted-foreground text-xs">
            {tfNow("llm.i348", "仅 anthropic 格式生效：把对话历史里回传的 thinking 块在发请求前剥掉。DeepSeek / OpenCode Zen等第三方兼容网关不要求回传 thinking，实测重放的 thinking 占长会话输入 token 的 40%以上——开启可显著省预算、同预算内跑更多轮次。Anthropic 官方 API 必须关闭。")}
          </p>
        </div>

        <div className="grid gap-2">
          <Label htmlFor="p-ua">{tfNow("llm.i133", "LLM 请求 User-Agent（可选）")}</Label>
          <Select
            value={uaPresetValue}
            onValueChange={(v) => {
              const preset = UA_PRESETS.find((x) => x.value === v);
              if (preset) setUserAgent(preset.ua);
            }}
          >
            <SelectTrigger id="p-ua">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectGroup>
                <SelectLabel>{tfNow("llm.i134", "编程工具（按客户端放行的网关用）")}</SelectLabel>
                {UA_PRESETS.filter((p) => p.value !== NONE && p.value !== CUSTOM_UA).map((p) =>
                  UA_TOOL_PRESETS.some((t) => t.value === p.value) ? (
                    <SelectItem key={`tool-${p.value}`} value={p.value}>
                      {p.label}
                    </SelectItem>
                  ) : null,
                )}
              </SelectGroup>
              <SelectGroup>
                <SelectLabel>{tfNow("llm.i135", "浏览器（WAF 拦 Go UA 时用）")}</SelectLabel>
                {UA_BROWSER_PRESETS.map((p) => (
                  <SelectItem key={p.value} value={p.value}>
                    {p.label}
                  </SelectItem>
                ))}
              </SelectGroup>
              <SelectItem value={NONE}>{tfNow("llm.i136", "不覆盖（默认 Go UA）")}</SelectItem>
              <SelectItem value={CUSTOM_UA}>{tfNow("llm.i137", "自定义（手输）")}</SelectItem>
            </SelectContent>
          </Select>
          <Input
            className="font-mono text-xs"
            placeholder={tfNow("llm.i138", "自定义 User-Agent（选了模板会自动填入，可再改）")}
            value={userAgent}
            onChange={(e) => setUserAgent(e.target.value)}
          />
        </div>

        <div className="grid gap-4 sm:grid-cols-2">
          <div className="grid gap-2">
            <Label htmlFor="p-priority">{tfNow("llm.i139", "轮询优先级（数字越大越先）")}</Label>
            <Input id="p-priority" inputMode="numeric" value={priority} onChange={(e) => setPriority(e.target.value)} />
            <p className="text-muted-foreground text-xs">
              {tfNow("llm.i140", "激活配置恒为第 1 顺位，与本值无关；相同优先级轮流打头。")}
            </p>
          </div>
          <div className="flex items-center justify-between gap-4 rounded-md border px-3 py-2">
            <div>
              <Label htmlFor="p-pool-exclude">{tfNow("llm.i141", "不参与轮询")}</Label>
              <p className="text-muted-foreground text-xs">
                {tfNow("llm.i142", "不作为故障转移目标，但仍可被 Agent / 任务显式指定。")}
              </p>
            </div>
            <Switch id="p-pool-exclude" checked={poolExclude} onCheckedChange={setPoolExclude} />
          </div>
        </div>

        <ProfileRetryFields value={retry} onChange={setRetry} />
      </CollapsibleContent>
    </Collapsible>
  );

  return (
    <Sheet open={open} onOpenChange={handleClose}>
      <SheetContent side="right" className="flex w-full! max-w-none! flex-col gap-0 p-0 sm:min-w-[420px]! sm:max-w-xl!">
        <SheetHeader className="px-4">
          <SheetTitle className="flex items-center gap-2">
            {isNew ? tfNow("llm.i143", "新建模型配置") : tfNow("llm.i144", "编辑：{name}", { name: profile?.name })}
            {profile?.is_default && (
              <Badge variant="outline" className="border-amber-400/50 text-amber-500">
                {tfNow("llm.i349", "激活中")}
              </Badge>
            )}
          </SheetTitle>
          <SheetDescription>
            {isNew
              ? tfNow("llm.i145", "三步完成：选厂商 → 粘 Key → 选模型。保存后自动验证连通性。")
              : tfNow("llm.i146", "修改后点击保存；激活配置保存后对全部 Agent 立即生效。")}
          </SheetDescription>
        </SheetHeader>

        <div className="flex min-h-0 flex-1 flex-col gap-4 overflow-y-auto px-4 pb-4">
          {isNew ? (
            <>
              {/* 步骤指示：编号圆点 + 完成勾 + 连线 */}
              <div className="flex items-center gap-1.5">
                {[tfNow("llm.i147", "选厂商"), tfNow("llm.i148", "填凭据"), tfNow("llm.i149", "选模型")].map(
                  (label, i) => {
                    const n = i + 1;
                    const done = step > n;
                    const active = step === n;
                    return (
                      <React.Fragment key={label}>
                        {i > 0 && <div className={cn("h-px w-6", done ? "bg-primary/60" : "bg-border")} />}
                        <div className="flex items-center gap-1.5">
                          <span
                            className={cn(
                              "flex size-5 items-center justify-center rounded-full text-[10px] font-semibold transition-colors",
                              done && "bg-primary text-primary-foreground",
                              active && "border-2 border-primary text-primary",
                              !done && !active && "border border-border text-muted-foreground",
                            )}
                          >
                            {done ? <CheckIcon className="size-3" /> : n}
                          </span>
                          <span
                            className={cn("text-xs", active ? "font-medium text-foreground" : "text-muted-foreground")}
                          >
                            {label}
                          </span>
                        </div>
                      </React.Fragment>
                    );
                  },
                )}
              </div>

              {step === 1 && (
                <>
                  <div className="flex flex-wrap items-center gap-1.5">
                    <button
                      type="button"
                      onClick={() => setPresetCategory("all")}
                      className={cn(
                        "rounded-full border px-2.5 py-1 text-xs transition-colors",
                        presetCategory === "all"
                          ? "border-primary bg-primary/10 text-primary"
                          : "text-muted-foreground hover:border-primary/40 hover:text-foreground",
                      )}
                    >
                      {tfNow("llm.i350", "全部（")}{presets.length}）
                    </button>
                    {presetCategories.map((c) => (
                      <button
                        key={c.key}
                        type="button"
                        onClick={() => setPresetCategory(c.key)}
                        className={cn(
                          "rounded-full border px-2.5 py-1 text-xs transition-colors",
                          presetCategory === c.key
                            ? "border-primary bg-primary/10 text-primary"
                            : "text-muted-foreground hover:border-primary/40 hover:text-foreground",
                        )}
                      >
                        {c.label}
                      </button>
                    ))}
                  </div>
                  <Input
                    placeholder={tfNow("llm.i150", "搜索厂商名称或域名…")}
                    value={presetSearch}
                    onChange={(e) => setPresetSearch(e.target.value)}
                  />
                  <div className="grid gap-2 sm:grid-cols-2">
                    {filteredPresets.map((p) => {
                      const selected = presetId === p.id;
                      const dot = CATEGORY_DOTS[p.category] ?? "bg-amber-500";
                      return (
                        <button
                          key={p.id}
                          type="button"
                          onClick={() => pickPreset(p)}
                          className={cn(
                            "relative rounded-lg border p-3 text-left transition-all hover:border-primary/50 hover:shadow-sm",
                            selected && "border-primary bg-primary/5 ring-1 ring-primary",
                          )}
                        >
                          {selected && <CheckIcon className="absolute top-2 right-2 size-4 text-primary" />}
                          <div className="flex items-center gap-1.5">
                            <span className={cn("size-1.5 shrink-0 rounded-full", dot)} />
                            <span className="truncate text-sm font-medium">{p.name}</span>
                            <span className="ml-auto shrink-0 text-muted-foreground text-[10px]">
                              {FORMAT_LABELS[p.format]}
                            </span>
                          </div>
                          {p.base_url && (
                            <p className="mt-1 truncate font-mono text-muted-foreground text-[11px]">{p.base_url}</p>
                          )}
                          <p className="mt-1 line-clamp-2 text-muted-foreground text-xs">{p.note}</p>
                          {p.models.length > 0 && (
                            <p className="mt-1.5 text-muted-foreground/80 text-[10px]">
                              {p.models.length} {tfNow("llm.i351", "个常用模型 ·")} {p.models[0].context_k}{tfNow("llm.i352", "K 窗口")}
                            </p>
                          )}
                        </button>
                      );
                    })}
                    {filteredPresets.length === 0 && (
                      <p className="text-muted-foreground col-span-full py-6 text-center text-sm">
                        {tfNow("llm.i353", "没有匹配的预设；可下拉到「自定义中转站」手动填写。")}
                      </p>
                    )}
                  </div>
                </>
              )}

              {step === 2 && (
                <>
                  {activePreset && (
                    <div className="rounded-lg border bg-muted/30 px-3 py-2 text-sm">
                      <span className="font-medium">{activePreset.name}</span>
                      <span className="ml-2 text-muted-foreground text-xs">{FORMAT_LABELS[activePreset.format]}</span>
                      <button type="button" className="ml-2 text-primary text-xs underline" onClick={() => setStep(1)}>
                        {tfNow("chat.i049", "更换")}
                      </button>
                    </div>
                  )}
                  {nameField}
                  {keyField}
                  {(presetId === "custom-relay" || !activePreset?.base_url) && baseUrlField}
                  {proxyField}
                </>
              )}

              {step === 3 && (
                <>
                  {modelField}
                  {cwField}
                  {promptSection}
                  {effortRefsSection}
                  {advancedSection}
                </>
              )}
            </>
          ) : (
            <>
              {/* 编辑模式：核心区 + 高级折叠 */}
              {nameField}
              {modelField}
              {cwField}
              {baseUrlField}
              {keyField}
              {proxyField}
              {promptSection}
              {advancedSection}
            </>
          )}
        </div>

        {/* 底部操作条 */}
        <div className="flex items-center gap-2 border-t px-4 py-3">
          {isNew ? (
            <>
              {step > 1 && (
                <Button variant="outline" size="sm" onClick={() => setStep(step - 1)} disabled={saving}>
                  <ArrowLeftIcon /> {tfNow("llm.i354", "上一步")}
                </Button>
              )}
              <div className="ml-auto flex items-center gap-2">
                {step < 3 ? (
                  <Button
                    size="sm"
                    onClick={() => {
                      if (step === 1 && !presetId) {
                        toast.error(tfNow("llm.i151", "先选择一个厂商预设"));
                        return;
                      }
                      if (step === 2) {
                        if (!name.trim()) {
                          toast.error(tfNow("llm.i152", "先填写名称"));
                          return;
                        }
                        if (!apiKey.trim() && !keyHint) {
                          toast.error(tfNow("llm.i153", "先粘贴 API Key（没有 Key 的配置无法调用）"));
                          return;
                        }
                        if (presetId === "custom-relay" && !baseUrl.trim()) {
                          toast.error(tfNow("llm.i154", "自定义中转站需要填写 Base URL"));
                          return;
                        }
                      }
                      setStep(step + 1);
                    }}
                  >
                    {tfNow("llm.i355", "下一步")} <ArrowRightIcon />
                  </Button>
                ) : (
                  <>
                    <Button variant="outline" size="sm" onClick={() => void save(false)} disabled={saving}>
                      <SaveIcon /> {tfNow("llm.i356", "仅保存")}
                    </Button>
                    <Button size="sm" onClick={() => void save(saveAndActivate)} disabled={saving}>
                      {saving ? <Loader2Icon className="animate-spin" /> : <ZapIcon />} {tfNow("common.save", "保存")}
                      {saveAndActivate ? tfNow("llm.i155", "并激活") : ""}
                    </Button>
                  </>
                )}
              </div>
            </>
          ) : (
            <>
              <Button variant="outline" size="sm" onClick={() => void testConnection()} disabled={testing}>
                {testing ? <Loader2Icon className="animate-spin" /> : <PlugZapIcon />} {tfNow("mcp.i027", "测试连接")}
              </Button>
              <Button className="ml-auto" size="sm" onClick={() => void save(false)} disabled={saving}>
                {saving ? <Loader2Icon className="animate-spin" /> : <SaveIcon />} {tfNow("common.save", "保存")}
              </Button>
            </>
          )}
        </div>

        {/* 新建第 3 步的保存并激活开关 */}
        {isNew && step === 3 && (
          <div className="flex items-center gap-2 border-t px-4 py-2 text-sm">
            <Switch checked={saveAndActivate} onCheckedChange={setSaveAndActivate} id="save-activate" />
            <Label htmlFor="save-activate" className="cursor-pointer text-muted-foreground">
              {tfNow("llm.i357", "保存后设为激活配置（现有任务不受影响，下一轮开始使用）")}
            </Label>
          </div>
        )}

        {/* 草稿关闭确认 */}
        <AlertDialog open={confirmClose} onOpenChange={setConfirmClose}>
          <AlertDialogContent>
            <AlertDialogHeader>
              <AlertDialogTitle>{tfNow("llm.i156", "放弃未保存的更改？")}</AlertDialogTitle>
              <AlertDialogDescription>
                {tfNow("llm.i157", "抽屉里有尚未保存的修改，关闭后这些输入会丢失。")}
              </AlertDialogDescription>
            </AlertDialogHeader>
            <AlertDialogFooter>
              <AlertDialogCancel>{tfNow("llm.i158", "继续编辑")}</AlertDialogCancel>
              <AlertDialogAction
                variant="destructive-solid"
                onClick={() => {
                  setConfirmClose(false);
                  onOpenChange(false);
                }}
              >
                {tfNow("llm.i358", "放弃更改")}
              </AlertDialogAction>
            </AlertDialogFooter>
          </AlertDialogContent>
        </AlertDialog>
      </SheetContent>
    </Sheet>
  );
}
