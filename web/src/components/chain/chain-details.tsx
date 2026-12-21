"use client";

import * as React from "react";

import { CopyIcon } from "lucide-react";
import { toast } from "sonner";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { api } from "@/lib/api";
import type { ChainItem, Target } from "@/lib/chain-model";
import { modeLabel, promptScopeLabel } from "@/lib/chain-model";
import { EFFORT_LEVELS, fromStore, toStore } from "@/lib/effort";
import { tfNow } from "@/lib/i18n/now";
import type {
  AgentPromptChain as AgentPromptChainData,
  PromptChainMCP,
  PromptChainSegment,
  PromptChainSkill,
  PromptChainTool,
} from "@/lib/types";
import { cn } from "@/lib/utils";

import { StatusWord } from "./chain-status";

const fmt = (n: number) => n.toLocaleString("en-US");
const copyCls = "text-xs focus-visible:ring-2 focus-visible:ring-foreground";

/** 键值：88px 的键列 + 弹性值列；键用 12px，值用 14px。 */
export function Kv({ rows }: { rows: [string, React.ReactNode][] }) {
  return (
    <dl className="mb-3.5 grid grid-cols-[88px_minmax(0,1fr)] gap-x-3 gap-y-1.5">
      {rows.map(([k, v], i) => (
        <React.Fragment key={`${k}-${i}`}>
          <dt className="text-muted-foreground text-xs leading-5">{k}</dt>
          <dd className="m-0 break-words text-sm leading-5">{v}</dd>
        </React.Fragment>
      ))}
    </dl>
  );
}

/** 分组详情共用的成员列表：成员状态与顺序都来自模型，不各自解释接口数据。 */
export function MemberList({ item, onSelect }: { item: ChainItem; onSelect: (id: string) => void }) {
  const kids = item.children ?? [];
  if (kids.length === 0) return null;
  return (
    <div>
      <div className="mb-1.5 text-muted-foreground text-xs">{tfNow("chain.i192", "成员")} {kids.length} {tfNow("common.items", "项")}</div>
      <div className="grid gap-0.5">
        {kids.map((c) => (
          <button
            key={c.id}
            type="button"
            className="flex min-h-8 w-full items-center gap-2 rounded-md px-2 py-1 text-left hover:bg-accent focus-visible:ring-2 focus-visible:ring-foreground"
            onClick={() => onSelect(c.id)}
          >
            <span className="min-w-0 flex-1 truncate text-sm" title={c.title}>
              {c.title}
            </span>
            <StatusWord state={c.state} word={c.stateWord} />
            {c.chars != null && (
              <span className="font-mono text-muted-foreground text-xs tabular-nums">{fmt(c.chars)}</span>
            )}
          </button>
        ))}
      </div>
    </div>
  );
}

function leadOf(seg: PromptChainSegment): string {
  switch (seg.kind) {
    case "profile_prompt":
      return tfNow(
        "chain.i006",
        "用户自写的纯文本，分两层：配置默认（LLM 配置页）与本 Agent 覆盖（本页）。覆盖优先且不受继承开关限制；平台不解析变量，注入位置决定它出现在正文前、正文后还是替换正文。",
      );
    case "body":
      return seg.present
        ? tfNow("chain.i007", "提示词正文；来源：{source}，可在 Agent 设置中编辑。", {
            source: seg.source_label || seg.source,
          })
        : tfNow("chain.i008", "已被独立提示词替换；技能索引与代码硬尾巴仍然保留。");
    case "skill_index":
      return tfNow("chain.i009", "宿主从已绑定 Skill 生成的速查块；只列名称与描述，正文按需加载。");
    case "host":
      return tfNow("chain.i010", "宿主按部署环境注入的本机工具清单；配置层不覆盖。");
    case "code_tail":
      return tfNow("chain.i011", "代码常量，UI 不可改；配置层不能越过硬边界。");
    default:
      return tfNow("chain.i012", "只读投影；运行时段不展开正文。");
  }
}

export function SegmentDetail({
  seg,
  onCopyText,
}: {
  seg?: PromptChainSegment;
  onCopyText: (text: string, what: string) => void;
}) {
  if (!seg) return <p className="text-muted-foreground text-sm">{tfNow("chain.i013", "（段不存在）")}</p>;
  const text = seg.text.replace(/^[\r\n]+/, "");
  // 配置了但未生效的独立提示词仍带原文：详情要能看出用户写了什么，同时如实标未生效。
  const showText = seg.available && text !== "" && (seg.present || seg.kind === "profile_prompt");
  return (
    <div className="grid gap-3">
      <p className="text-muted-foreground text-xs leading-relaxed">{leadOf(seg)}</p>
      <Kv
        rows={[
          [tfNow("shell.egress.sourcePrefix", "来源"), seg.source_label || seg.source],
          [tfNow("chain.i014", "字符"), seg.chars ? fmt(seg.chars) : "0"],
          [
            tfNow("tasks.table.status", "状态"),
            seg.present ? tfNow("chain.i015", "参与装配") : tfNow("chain.i016", "未生效"),
          ],
        ]}
      />
      {seg.gate && <p className="text-muted-foreground text-xs">{tfNow("chain.i193", "门控：")}{seg.gate}</p>}
      {!seg.present && seg.reason && <p className="text-muted-foreground text-xs">{seg.reason}</p>}
      {!seg.present && seg.kind === "profile_prompt" && text !== "" && (
        <p className="text-muted-foreground text-xs">{tfNow("chain.i017", "以下为配置中的原文，本次装配未注入。")}</p>
      )}
      {showText && (
        <>
          <Button
            size="sm"
            variant="outline"
            className={cn("justify-self-start", copyCls)}
            onClick={() =>
              onCopyText(text, seg.present ? tfNow("chain.i018", "这段提示词") : tfNow("chain.i019", "配置原文"))
            }
          >
            <CopyIcon className="size-3.5" />{" "}
            {seg.present ? tfNow("chain.i020", "复制这段") : tfNow("chain.i021", "复制原文")}
          </Button>
          <pre className="max-h-80 overflow-auto whitespace-pre-wrap break-words rounded-md border bg-muted/40 p-3 font-mono text-xs leading-relaxed">
            {text}
          </pre>
        </>
      )}
      <p className="rounded-md border bg-muted/20 p-3 text-muted-foreground text-xs leading-relaxed">
        {tfNow("chain.i194", "只读投影：不连接 MCP、不含凭据；运行时段只显示注入位置与条件，不展开正文。")}
      </p>
    </div>
  );
}

export function DeferredDetail({ chain, onSelect }: { chain: AgentPromptChainData; onSelect: (id: string) => void }) {
  const seg = chain.segments.find((s) => s.kind === "deferred_tools");
  return (
    <div className="grid gap-3">
      <p className="text-muted-foreground text-xs leading-relaxed">
        {tfNow("chain.i195", "延迟工具的 schema 作为独立的第二 system 段随请求下发；静态视图不连接 MCP。")}
      </p>
      {chain.tools.deferred_names.length > 0 && (
        <div>
          <div className="mb-1.5 text-muted-foreground text-xs">{tfNow("chain.i196", "延迟工具（")}{chain.tools.deferred_names.length}）</div>
          <div className="flex flex-wrap gap-1">
            {chain.tools.deferred_names.map((name) => (
              <Badge key={name} variant="outline" className="px-1.5 py-0 font-mono text-xs">
                {name}
              </Badge>
            ))}
          </div>
        </div>
      )}
      {seg && (
        <button
          type="button"
          className="rounded-md border px-2 py-1.5 text-left hover:bg-accent focus-visible:ring-2 focus-visible:ring-foreground"
          onClick={() => onSelect(`seg:${seg.key}`)}
        >
          <span className="block truncate text-sm">{seg.title}</span>
          <span className="mt-0.5 block text-muted-foreground text-xs">
            {seg.gate || seg.reason || tfNow("chain.i022", "条件注入")}
          </span>
        </button>
      )}
    </div>
  );
}

export function LLMDetail({
  chain,
  onCopyText,
}: {
  chain: AgentPromptChainData;
  onCopyText: (text: string, what: string) => void;
}) {
  const llm = chain.llm;
  const profile = chain.segments.find((s) => s.kind === "profile_prompt");
  const profileText = (profile?.text ?? "").replace(/^[\r\n]+|[\r\n]+$/g, "");
  const proof = `${chain.agent_key} → #${llm.profile_id ?? "?"} · ${llm.source_label} · ${llm.prompt_scope ?? "none"} · ${modeLabel(llm.prompt_mode)} · inherit ${llm.prompt_apply_inherited ? "on" : "off"} · ${fmt(llm.prompt_chars)}c`;
  const effortSource =
    llm.effort_source === "override"
      ? tfNow("chain.i023", "覆盖（本 Agent）")
      : llm.effort_source === "profile"
        ? tfNow("chain.i024", "配置自身")
        : tfNow("llm.i101", "未设置");
  return (
    <div className="grid gap-3">
      <Kv
        rows={[
          [
            tfNow("mcp.i033", "配置"),
            tfNow("chain.i025", "{name}{profileId}", {
              name: llm.name || tfNow("ag.i147", "未解析"),
              profileId: llm.profile_id ? ` · #${llm.profile_id}` : "",
            }),
          ],
          [
            tfNow("tasks.i110", "模型"),
            <span className="font-mono text-xs">{`${llm.format} · ${llm.model || "—"}`}</span>,
          ],
          [tfNow("shell.egress.sourcePrefix", "来源"), llm.source_label],
          [
            tfNow("llm.i292", "独立提示词"),
            llm.prompt_scope === "agent_disabled"
              ? tfNow("chain.i026", "本 Agent 已关闭（不注入）")
              : tfNow("chain.i027", "{promptScope} · {promptMode} · {promptChars} 字符 · {promptActive}", {
                  promptScope: promptScopeLabel(llm.prompt_scope),
                  promptMode: modeLabel(llm.prompt_mode),
                  promptChars: fmt(llm.prompt_chars),
                  promptActive: llm.prompt_active ? tfNow("chain.i028", "生效") : tfNow("chain.i016", "未生效"),
                }),
          ],
          [
            tfNow("llm.i102", "配置默认"),
            tfNow("chain.i029", "{defaultPromptMode} · {defaultPromptChars} 字符 · 继承开关{promptApplyInherited}", {
              defaultPromptMode: modeLabel(llm.default_prompt_mode ?? ""),
              defaultPromptChars: fmt(llm.default_prompt_chars ?? 0),
              promptApplyInherited: llm.prompt_apply_inherited ? tfNow("chain.i030", "开") : tfNow("llm.i294", "关"),
            }),
          ],
          [
            tfNow("chain.i031", "思考强度"),
            tfNow("chain.i032", "{effort}（{effortsource}）", {
              effort: llm.effort || tfNow("llm.i101", "未设置"),
              effortsource: effortSource,
            }),
          ],
        ]}
      />
      <p className="text-muted-foreground text-xs leading-relaxed">
        {tfNow("chain.i197", "独立提示词分两层：")}<b>{tfNow("llm.i102", "配置默认")}</b>{tfNow("chain.i198", "在 LLM配置页编辑，只在绑定或开启「继承时也生效」时注入；")}
        <b>{tfNow("chain.i033", "本 Agent 覆盖")}</b>{tfNow("chain.i199", "在下方编辑，始终优先，且不受继承开关限制。")}
      </p>
      <p className="text-muted-foreground text-xs leading-relaxed">
        {tfNow("chain.i200", "静态视图：按预览 / 显式绑定 / 全局激活解析；任务链与会话 pin 下运行时可能使用别的配置。")}
      </p>
      {profile && !profile.present && profile.reason && (
        <p className="text-muted-foreground text-xs">{profile.reason}</p>
      )}
      <div className="flex flex-wrap items-center gap-2">
        <Button
          size="sm"
          variant="outline"
          className={copyCls}
          onClick={() => onCopyText(proof, tfNow("chain.i034", "解析证明"))}
        >
          <CopyIcon className="size-3.5" /> {tfNow("chain.i201", "复制证明串")}
        </Button>
        <code
          className="min-w-0 flex-1 truncate rounded-md border bg-muted/30 px-2 py-1 font-mono text-muted-foreground text-xs"
          title={proof}
        >
          {proof}
        </code>
      </div>
      {profileText && (
        <>
          <p className="text-muted-foreground text-xs">
            {profile?.present
              ? tfNow("chain.i035", "已进入装配的独立提示词原文")
              : tfNow("chain.i036", "配置中的原文，本次装配未注入")}
          </p>
          <pre className="max-h-80 overflow-auto whitespace-pre-wrap break-words rounded-md border bg-muted/40 p-3 font-mono text-xs leading-relaxed">
            {profileText}
          </pre>
        </>
      )}
    </div>
  );
}

const SKILL_STATE_LABEL = {
  described: tfNow("chain.i037", "有描述"),
  name_only: tfNow("chain.i038", "仅名称（预算用尽）"),
  absent: tfNow("chain.i039", "不在速查块"),
} as const;

export function SkillDetail({ skill }: { skill?: PromptChainSkill }) {
  if (!skill) return <p className="text-muted-foreground text-sm">{tfNow("chain.i040", "（Skill 不存在）")}</p>;
  return (
    <div className="grid gap-3">
      <p className="text-muted-foreground text-xs leading-relaxed">
        {tfNow("chain.i202", "Skill 是按需加载的能力包：速查块只列名称与描述，正文在模型需要时按名加载。")}
      </p>
      <Kv
        rows={[
          [tfNow("chain.i041", "速查块"), (skill.index_state ? SKILL_STATE_LABEL[skill.index_state] : undefined) ?? tfNow("chain.i039", "不在速查块")],
          [
            tfNow("chain.i042", "MCP 门控"),
            skill.mcp_gated.length ? skill.mcp_gated.join("、") : tfNow("common.none", "无"),
          ],
          [
            tfNow("chain.i043", "绑定"),
            skill.in_index ? tfNow("chain.i044", "已绑定 · 进速查") : tfNow("chain.i045", "已绑定 · 索引外"),
          ],
        ]}
      />
      {skill.description ? (
        <div>
          <div className="mb-1.5 text-muted-foreground text-xs">{tfNow("chain.i046", "描述全文")}</div>
          <p className="text-sm leading-relaxed">{skill.description}</p>
        </div>
      ) : (
        <p className="text-muted-foreground text-xs">{tfNow("ag.noDesc", "（无描述）")}</p>
      )}
    </div>
  );
}

export function ToolsDetail({ chain }: { chain: AgentPromptChainData }) {
  return (
    <div className="grid gap-3">
      <p className="text-muted-foreground text-xs leading-relaxed">
        {tfNow("chain.i203", "工具 schema 不进入 system 文本，随请求单独下发；延迟工具走第二 system 段。")}
      </p>
      <ToolGroup name={tfNow("ag.builtin", "内置")} items={chain.tools.builtin} />
      <ToolGroup name={tfNow("ag.custom", "自定义")} items={chain.tools.custom} />
      <ToolGroup name={tfNow("traffic.title", "流量")} items={chain.tools.traffic} />
      <ToolGroup name="Shell" items={chain.tools.shell} />
      {chain.tools.deferred_names.length > 0 && (
        <div>
          <div className="mb-1.5 text-muted-foreground text-xs">{tfNow("chain.i204", "延迟 schema（")}{chain.tools.deferred_names.length}）</div>
          <p className="font-mono text-muted-foreground text-xs leading-relaxed">
            {chain.tools.deferred_names.join("、")}
          </p>
        </div>
      )}
    </div>
  );
}

function ToolLine({ item }: { item: PromptChainTool }) {
  return (
    <li className="rounded-md border px-2 py-1.5">
      <div className="flex flex-wrap items-center gap-2">
        <span className="font-mono text-sm">{item.key}</span>
        {item.deferred && (
          <Badge variant="outline" className="px-1.5 py-0 text-xs">
            {tfNow("chain.i205", "延迟 schema")}
          </Badge>
        )}
        {item.gate && (
          <Badge variant="outline" className="px-1.5 py-0 text-muted-foreground text-xs">
            {item.gate}
          </Badge>
        )}
      </div>
      {item.description && <p className="mt-0.5 line-clamp-2 text-muted-foreground text-xs">{item.description}</p>}
    </li>
  );
}

function ToolGroup({ name, items }: { name: string; items: PromptChainTool[] }) {
  if (items.length === 0) return null;
  return (
    <div>
      <div className="mb-1.5 text-muted-foreground text-xs">
        {name}（{items.length}）
      </div>
      <ul className="grid gap-1">
        {items.map((t) => (
          <ToolLine key={t.key} item={t} />
        ))}
      </ul>
    </div>
  );
}

export function MCPDetail({ mcp }: { mcp?: PromptChainMCP }) {
  if (!mcp) return <p className="text-muted-foreground text-sm">{tfNow("chain.i047", "（MCP 不存在）")}</p>;
  const health =
    mcp.health === "ok"
      ? tfNow("chain.i048", "健康")
      : mcp.health === "failed"
        ? tfNow("chain.i049", "上次失败")
        : tfNow("mcp.i007", "未检查");
  return (
    <div className="grid gap-3">
      <Kv
        rows={[
          ["transport", mcp.transport],
          [tfNow("chain.i048", "健康"), health],
          [tfNow("nav.tools", "工具"), tfNow("chain.i050", "{toolCount} 个", { toolCount: mcp.tool_count })],
          [
            tfNow("chain.i051", "缓存"),
            mcp.cache_stale ? tfNow("chain.i052", "可能过期") : tfNow("chain.i053", "新鲜"),
          ],
        ]}
      />
      <p className="text-muted-foreground text-xs leading-relaxed">
        {tfNow("icept.i085", "模式")} {mcp.mode}
        {mcp.skill ? tfNow("chain.i054", " · 随 Skill「{skill}」解锁", { skill: mcp.skill }) : ""}{tfNow("chain.i206", "；只读缓存，不连接。")}
        {mcp.last_error ? tfNow("chain.i055", " 上次错误：{lastError}", { lastError: mcp.last_error }) : ""}
      </p>
      <ul className="grid gap-0.5">
        {mcp.tools.map((t) => (
          <li key={t.name} className="font-mono text-xs leading-relaxed">
            {t.name}
            {t.description && <span className="ml-1 font-sans text-muted-foreground">— {t.description}</span>}
          </li>
        ))}
      </ul>
    </div>
  );
}

/** 模型请求的装配结果预览：按拼接顺序列出每段开头，点击定位到该段。 */
export function ModelDetail({
  chain,
  items,
  onSelect,
  onCopyStatic,
}: {
  chain: AgentPromptChainData;
  items: ChainItem[];
  onSelect: (id: string) => void;
  onCopyStatic: () => void;
}) {
  const ordered = items.filter((i) => i.group === "system" && i.order != null);
  const previewOf = (it: ChainItem): string => {
    const t = it.target;
    if (t.kind === "segment") {
      const seg = chain.segments.find((s) => s.key === t.key);
      if (!seg || !seg.available) return tfNow("chain.i056", "〔运行时才有，未采集〕");
      const line = seg.text.replace(/^\s+/, "").split("\n")[0]?.trim();
      return line || tfNow("chain.i057", "（{chars} 字符）", { chars: fmt(seg.chars) });
    }
    if (t.kind === "code") {
      const first = chain.segments
        .filter((s) => s.kind === "code_tail" && s.present && s.available)
        .map((s) => s.text.replace(/^\s+/, "").split("\n")[0]?.trim())
        .find(Boolean);
      return first || tfNow("chain.i058", "〔代码常量 · {chars} 字符〕", { chars: fmt(it.chars ?? 0) });
    }
    if (t.kind === "runtime") return tfNow("chain.i056", "〔运行时才有，未采集〕");
    return it.note;
  };
  return (
    <div className="grid gap-3">
      <Kv
        rows={[
          ["system", tfNow("chain.i059", "{chars} 字符", { chars: fmt(chain.totals.chars) })],
          ["tokens", tfNow("chain.i060", "约 {estTokens}", { estTokens: fmt(chain.totals.est_tokens) })],
          ["tools", tfNow("chain.i061", "{total} 个", { total: chain.tools.total })],
          [tfNow("chain.i062", "第二 system"), tfNow("chain.i022", "条件注入")],
        ]}
      />
      <div>
        <div className="mb-1.5 text-muted-foreground text-xs">
          {tfNow("chain.i063", "装配结果预览 · 点击定位到该段")}
        </div>
        <div className="overflow-hidden rounded-md border">
          {ordered.map((it) => (
            <button
              key={it.id}
              type="button"
              className="grid w-full grid-cols-[104px_minmax(0,1fr)] items-start border-t text-left first:border-t-0 hover:bg-accent focus-visible:ring-2 focus-visible:ring-foreground"
              onClick={() => onSelect(it.id)}
            >
              <span className="h-full border-r px-2 py-1.5 text-muted-foreground text-xs">
                {it.order} {it.title}
              </span>
              <span className="min-w-0 truncate px-2.5 py-1.5 font-mono text-xs">{previewOf(it)}</span>
            </button>
          ))}
        </div>
      </div>
      <Button size="sm" variant="outline" className={cn("justify-self-start", copyCls)} onClick={onCopyStatic}>
        <CopyIcon className="size-3.5" /> {tfNow("chain.i207", "复制静态提示词")}
      </Button>
      {chain.warnings.length > 0 && (
        <ul className="list-disc pl-5 text-muted-foreground text-xs">
          {chain.warnings.map((w, i) => (
            <li key={i}>{w}</li>
          ))}
        </ul>
      )}
    </div>
  );
}

export function ExcludedToolDetail({ tool }: { tool?: { key: string; reason: string } }) {
  if (!tool) return <p className="text-muted-foreground text-sm">{tfNow("chain.i064", "（工具不存在）")}</p>;
  return (
    <Kv
      rows={[
        [tfNow("nav.tools", "工具"), <span className="font-mono text-xs">{tool.key}</span>],
        [tfNow("tasks.table.status", "状态"), tfNow("chain.i065", "未进入本次请求")],
        [tfNow("chain.i066", "原因"), tool.reason],
      ]}
    />
  );
}

type PromptChoice = "inherit" | "override" | "disabled";

function choiceOf(scope?: string): PromptChoice {
  return scope === "agent_override" ? "override" : scope === "agent_disabled" ? "disabled" : "inherit";
}

const PROMPT_CHOICE_LABEL: Record<PromptChoice, string> = {
  inherit: tfNow("chain.i067", "继承配置默认（无覆盖）"),
  override: tfNow("chain.i033", "本 Agent 覆盖"),
  disabled: tfNow("chain.i068", "不注入（仅本 Agent）"),
};

export function ConfigActions({
  chain,
  target,
  onReload,
  onDirtyChange,
}: {
  chain: AgentPromptChainData;
  target: Target;
  onReload: () => void;
  onDirtyChange: (dirty: boolean) => void;
}) {
  const [busy, setBusy] = React.useState(false);
  const [choice, setChoice] = React.useState<PromptChoice>(() => choiceOf(chain.llm.prompt_scope));
  const [prompt, setPrompt] = React.useState(chain.llm.prompt_text ?? "");
  const [mode, setMode] = React.useState(chain.llm.prompt_mode || "prepend");
  const dirtyRef = React.useRef(false);
  const pid = chain.llm.profile_id ?? 0;
  const scopeOnChain = choiceOf(chain.llm.prompt_scope);

  const setDirty = React.useCallback(
    (v: boolean) => {
      dirtyRef.current = v;
      onDirtyChange(v);
    },
    [onDirtyChange],
  );

  // 从链数据重置草稿：切换对象时无条件重置（上游 select 已处理未保存确认）；
  // 刷新链数据时只在没有未保存草稿时同步，绝不静默覆盖正在编辑的文本。
  const syncFromChain = React.useCallback(() => {
    setChoice(choiceOf(chain.llm.prompt_scope));
    setPrompt(chain.llm.prompt_text ?? "");
    setMode(chain.llm.prompt_mode || "prepend");
    dirtyRef.current = false;
    onDirtyChange(false);
  }, [chain.llm.prompt_scope, chain.llm.prompt_text, chain.llm.prompt_mode, onDirtyChange]);

  const segKey = target.kind === "segment" ? target.key : "";
  const surface = chain.segments.find((s) => s.key === segKey);
  // 「正文」对象不再挂提示词编辑器：它只代表正文；独立提示词只在专属对象与
  // 「LLM 配置」对象上编辑，避免在正文对象里误改配置级/Agent 级提示词。
  const showPromptSurface = target.kind === "llm" || surface?.kind === "profile_prompt";
  const targetKey = target.kind === "segment" ? `${target.kind}:${target.key}` : target.kind;

  React.useEffect(() => {
    syncFromChain();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [targetKey]);

  React.useEffect(() => {
    if (dirtyRef.current) return;
    syncFromChain();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [chain.llm.profile_id, chain.llm.prompt_scope, chain.llm.prompt_text, chain.llm.prompt_mode]);

  const setEffort = async (value: string) => {
    if (!pid) return;
    setBusy(true);
    try {
      if (!value) await api.deleteAgentEffortOverride(chain.agent_key, pid);
      else await api.setAgentEffortOverride(chain.agent_key, pid, value);
      toast.success(tfNow("chain.i069", "已更新思考强度覆盖（下一次模型调用生效）"));
      onReload();
    } catch (e) {
      toast.error((e as Error).message);
    } finally {
      setBusy(false);
    }
  };

  const savePrompt = async () => {
    if (!pid) return;
    if (choice === "override") {
      if (!prompt.trim()) {
        toast.error(tfNow("chain.i070", "覆盖需要非空正文；要关闭本 Agent 的注入请选择「不注入」"));
        return;
      }
      if ((chain.prompt_max_runes ?? 0) > 0 && Array.from(prompt).length > (chain.prompt_max_runes ?? 0)) {
        toast.error(
          tfNow("chain.i071", "独立提示词过长（上限 {promptMaxRunes} 字符）", {
            promptMaxRunes: chain.prompt_max_runes ?? 0,
          }),
        );
        return;
      }
    }
    setBusy(true);
    try {
      if (choice === "inherit") {
        await api.deleteAgentPromptOverride(chain.agent_key, pid);
        toast.success(
          tfNow("chain.i072", "已恢复继承配置默认（仅 {agentKey} × {pid}）", {
            agentKey: chain.agent_key,
            pid: chain.llm.name || `#${pid}`,
          }),
        );
      } else if (choice === "disabled") {
        await api.setAgentPromptOverride(chain.agent_key, pid, "", "");
        toast.success(
          tfNow("chain.i073", "已关闭 {agentKey} 的独立提示词（其它 Agent 不受影响）", { agentKey: chain.agent_key }),
        );
      } else {
        await api.setAgentPromptOverride(chain.agent_key, pid, prompt, mode);
        toast.success(
          tfNow("chain.i074", "已保存 {agentKey} 的覆盖（不影响其它 Agent）", { agentKey: chain.agent_key }),
        );
      }
      setDirty(false);
      onReload();
    } catch (e) {
      toast.error((e as Error).message);
    } finally {
      setBusy(false);
    }
  };

  if (!pid) {
    return (
      <p className="rounded-md border bg-muted/20 p-3 text-muted-foreground text-xs">
        {tfNow("chain.i208", "未解析到 LLM 配置，没有可在这里修改的项。")}
      </p>
    );
  }

  const defaultDesc = tfNow(
    "chain.i075",
    "配置默认：{defaultPromptChars} 字符 · {defaultPromptMode} · 继承开关{promptApplyInherited}",
    {
      defaultPromptChars: chain.llm.default_prompt_chars ?? 0,
      defaultPromptMode: modeLabel(chain.llm.default_prompt_mode ?? ""),
      promptApplyInherited: chain.llm.prompt_apply_inherited ? tfNow("chain.i030", "开") : tfNow("llm.i294", "关"),
    },
  );
  const saveDisabled =
    busy ||
    (choice === "inherit" && scopeOnChain === "inherit") ||
    (choice === "disabled" && scopeOnChain === "disabled") ||
    (choice === "override" && !prompt.trim());

  return (
    <div className="mb-3.5 grid gap-3 rounded-md border p-3">
      <div className="text-sm">{tfNow("chain.i076", "可配置 · 下一次模型调用生效")}</div>
      {chain.llm.source === "preview_override" && (
        <p className="-mt-2 text-muted-foreground text-xs">
          {tfNow("chain.i209", "预览：保存会写入（")}{chain.agent_key} × {chain.llm.name || `#${pid}`}{tfNow("chain.i210", "）的覆盖，不改变配置默认。")}
        </p>
      )}
      {showPromptSurface && (
        <label className="grid gap-1 text-muted-foreground text-xs">
          {tfNow("chain.i211", "思考强度覆盖（")}{chain.agent_key} {tfNow("chain.i212", "× 本配置）")}
          <select
            className="h-7 max-w-full rounded-md border bg-background px-1.5 text-foreground text-xs focus-visible:ring-2 focus-visible:ring-foreground"
            value={fromStore(chain.llm.effort_source === "override" ? (chain.llm.effort ?? "") : "")}
            disabled={busy}
            onChange={(e) => void setEffort(toStore(e.target.value))}
          >
            {EFFORT_LEVELS.map((o) => (
              <option key={o.value} value={o.value}>
                {o.label}
              </option>
            ))}
          </select>
        </label>
      )}
      {showPromptSurface && (
        <p className="text-muted-foreground text-xs">
          {tfNow("prox.i042", "当前生效：")}{chain.llm.effort || tfNow("llm.i101", "未设置")}（
          {chain.llm.effort_source === "override"
            ? tfNow("chain.i077", "overrides 覆盖")
            : chain.llm.effort_source === "profile"
              ? tfNow("chain.i024", "配置自身")
              : tfNow("llm.i101", "未设置")}
          ）
        </p>
      )}
      {showPromptSurface && (
        <details className="rounded-md border bg-background/60 p-2" open={surface?.kind === "profile_prompt"}>
          <summary className="cursor-pointer text-muted-foreground text-xs">
            {tfNow("chain.i213", "独立提示词（")}{chain.agent_key} × {chain.llm.name || tfNow("mcp.i033", "配置")} #{pid}）
            <span className="ml-1">· {promptScopeLabel(chain.llm.prompt_scope)}</span>
          </summary>
          <div className="mt-2 grid gap-2">
            <p className="text-muted-foreground text-xs leading-relaxed">
              {defaultDesc}{tfNow("chain.i214", "。本页只写")}<b>{tfNow("chain.i078", "本 Agent")}</b> {tfNow("chain.i215", "的覆盖；配置默认请到 LLM 配置页编辑。")}
            </p>
            <label className="grid gap-1 text-muted-foreground text-xs">
              {tfNow("chain.i216", "本 Agent 的选择")}
              <select
                className="h-7 max-w-full rounded-md border bg-background px-1.5 text-foreground text-xs focus-visible:ring-2 focus-visible:ring-foreground"
                value={choice}
                disabled={busy}
                onChange={(e) => {
                  setChoice(e.target.value as PromptChoice);
                  setDirty(true);
                }}
              >
                <option value="inherit">{PROMPT_CHOICE_LABEL.inherit}</option>
                <option value="override">{PROMPT_CHOICE_LABEL.override}</option>
                <option value="disabled">{PROMPT_CHOICE_LABEL.disabled}</option>
              </select>
            </label>
            {choice === "inherit" && (
              <p className="text-muted-foreground text-xs leading-relaxed">
                {tfNow("chain.i217", "本 Agent 不设覆盖，按现有规则使用配置默认（显式绑定总生效；任务链/全局看「继承时也生效」）。")}
              </p>
            )}
            {choice === "disabled" && (
              <p className="text-muted-foreground text-xs leading-relaxed">
                {tfNow("chain.i218", "本 Agent 不注入该配置的独立提示词；其它 Agent 的默认与覆盖都不受影响。")}
              </p>
            )}
            {choice === "override" && (
              <>
                <textarea
                  className="min-h-24 w-full resize-y rounded-md border bg-background px-2 py-1.5 font-mono text-xs leading-relaxed focus-visible:ring-2 focus-visible:ring-foreground"
                  value={prompt}
                  placeholder={tfNow("chain.i079", "纯文本，不做模板变量渲染")}
                  onChange={(e) => {
                    setPrompt(e.target.value);
                    setDirty(true);
                  }}
                />
                <div className="flex flex-wrap items-center gap-3 text-muted-foreground text-xs">
                  <select
                    className="h-7 rounded-md border bg-background px-1 text-foreground text-xs focus-visible:ring-2 focus-visible:ring-foreground"
                    value={mode}
                    onChange={(e) => {
                      setMode(e.target.value);
                      setDirty(true);
                    }}
                  >
                    <option value="prepend">{tfNow("chain.i080", "prepend（正文最前）")}</option>
                    <option value="append">{tfNow("chain.i081", "append（硬尾之前）")}</option>
                    <option value="replace">{tfNow("chain.i082", "replace（替换正文）")}</option>
                  </select>
                  <span className="ml-auto font-mono tabular-nums">
                    {Array.from(prompt).length}
                    {(chain.prompt_max_runes ?? 0) > 0 ? ` / ${chain.prompt_max_runes}` : ""} {tfNow("chain.i014", "字符")}
                  </span>
                </div>
                <p className="text-muted-foreground text-[11px] leading-relaxed">
                  {tfNow("chain.i219", "覆盖优先于配置默认，且不受「继承时也生效」限制；只作用于当前 Agent。")}
                </p>
              </>
            )}
            <button
              type="button"
              className="justify-self-start rounded-md bg-foreground px-2.5 py-1 font-medium text-background text-xs disabled:opacity-50 focus-visible:ring-2 focus-visible:ring-foreground"
              disabled={saveDisabled}
              onClick={() => void savePrompt()}
            >
              {choice === "inherit"
                ? tfNow("chain.i083", "恢复继承（删除覆盖）")
                : choice === "disabled"
                  ? tfNow("chain.i084", "保存为不注入")
                  : tfNow("chain.i085", "保存本 Agent 覆盖")}
            </button>
          </div>
        </details>
      )}
    </div>
  );
}
