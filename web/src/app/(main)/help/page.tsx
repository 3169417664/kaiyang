"use client";

import * as React from "react";

import Link from "next/link";

import {
  BookOpenIcon, CircleHelpIcon, CrosshairIcon, DatabaseIcon,
  NetworkIcon, RadarIcon, ServerIcon, ShieldCheckIcon, TerminalIcon, WorkflowIcon,
} from "lucide-react";

import { PageHeader } from "@/components/page-header";
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from "@/components/ui/collapsible";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { cn } from "@/lib/utils";

// ─────────────────────────────────────────────────────────────────────────────
// 帮助页：一页看完全部能力的「怎么用 + 注意什么」。
//
// 写作原则：
//   1. 只写平台真实行为（按钮名、接口、边界），不写营销话术；
//   2. 每个模块都回答三件事——是干什么的、点哪里、会踩什么坑；
//   3. 授权边界放在最前面，任何功能都以 task_scope 为上限。
// ─────────────────────────────────────────────────────────────────────────────

type NavItem = { id: string; label: string; icon: React.ComponentType<{ className?: string }> };

const NAV: NavItem[] = [
  { id: "start", label: "快速开始", icon: TerminalIcon },
  { id: "roles", label: "角色与权限", icon: ShieldCheckIcon },
  { id: "workflow", label: "任务与执行", icon: WorkflowIcon },
  { id: "asset", label: "资产与测绘", icon: RadarIcon },
  { id: "intranet", label: "内网作战", icon: NetworkIcon },
  { id: "arsenal", label: "WAF 对抗与武器库", icon: CrosshairIcon },
  { id: "deliver", label: "发现、证据与报告", icon: BookOpenIcon },
  { id: "config", label: "系统配置", icon: ServerIcon },
  { id: "faq", label: "常见问题", icon: CircleHelpIcon },
  { id: "ops", label: "运维与排障", icon: DatabaseIcon },
];

const FLOW = [
  {
    title: "1. 配 LLM",
    body: "系统 → LLM：新建配置填 Base URL / Model / API Key，保存后点「激活」。可用「测试」先验一次；模型报错去「日志」看分类与故障转移记录。",
    href: "/system/llm",
    action: "去配置",
  },
  {
    title: "2. 建任务",
    body: "任务 → 新建：写清目标、范围与验收标准，选场景分类（外网渗透/内网渗透/权限提升/漏洞利用/漏洞挖掘/代码审计）。范围即 task_scope，是唯一的授权边界。",
    href: "/function/tasks",
    action: "去建任务",
  },
  {
    title: "3. 推进与纠偏",
    body: "任务详情开「自主推进」：planner 读态势派意图、worker 执行并写回事实。方向不对就在「规划纠偏」里调优先级、暂停/纠正意图——planner 仍是唯一意图写者。",
    href: "/function/tasks",
    action: "打开任务",
  },
  {
    title: "4. 复核与交付",
    body: "发现页用 triage/复核确认证据；报告页生成中文 docx（章节、CVSS、截图、流量绑定齐全）。导出资产用资产页「导出 CSV」。",
    href: "/function/findings",
    action: "看发现",
  },
];

const ROLE_ROWS = [
  { role: "admin", desc: "全部能力：用户管理、LLM/工具/MCP 配置、C2/载荷实验室、系统设置、资产测绘 Key、VPS 台账、审计" },
  { role: "operator", desc: "业务面读写：任务、资产、发现、流量、报告、知识库、审核；不能改用户与高危配置" },
  { role: "viewer", desc: "只读：任务/资产/发现/流量/报告/仪表盘；不能执行、不能改配置、看不到审计" },
];

function Section({ id, title, icon: Icon, children }: {
  id: string;
  title: string;
  icon: React.ComponentType<{ className?: string }>;
  children: React.ReactNode;
}) {
  return (
    <section id={id} className="scroll-mt-20">
      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2 text-base">
            <Icon className="size-4" /> {title}
          </CardTitle>
        </CardHeader>
        <CardContent className="space-y-3">{children}</CardContent>
      </Card>
    </section>
  );
}

/** 模块说明块：标题 + 要点列表 + 可选注意。 */
function Module({ name, points, note, href }: {
  name: string;
  points: string[];
  note?: string;
  href?: string;
}) {
  return (
    <div className="rounded-lg border p-3">
      <div className="mb-1 flex flex-wrap items-center justify-between gap-2">
        <span className="font-medium text-sm">{name}</span>
        {href ? (
          <Button asChild size="sm" variant="ghost" className="h-7 px-2">
            <Link href={href}>打开</Link>
          </Button>
        ) : null}
      </div>
      <ul className="text-muted-foreground space-y-1 text-xs leading-relaxed">
        {points.map((p) => (
          <li key={p} className="flex gap-1.5">
            <span className="text-muted-foreground/60">·</span>
            <span>{p}</span>
          </li>
        ))}
      </ul>
      {note ? (
        <p className="mt-1.5 rounded bg-amber-500/10 px-2 py-1 text-[11px] text-amber-600 dark:text-amber-400">
          {note}
        </p>
      ) : null}
    </div>
  );
}

function Faq({ q, children }: { q: string; children: React.ReactNode }) {
  const [open, setOpen] = React.useState(false);
  return (
    <Collapsible open={open} onOpenChange={setOpen} className="rounded-md border">
      <CollapsibleTrigger className="flex w-full items-center justify-between gap-2 p-3 text-left">
        <span className="flex items-center gap-2 font-medium text-sm">
          <Badge variant="secondary">Q</Badge>
          {q}
        </span>
        <span className={cn("text-muted-foreground text-xs transition-transform", open && "rotate-90")}>›</span>
      </CollapsibleTrigger>
      <CollapsibleContent className="text-muted-foreground border-t px-3 py-2 text-xs leading-relaxed">
        {children}
      </CollapsibleContent>
    </Collapsible>
  );
}

export default function HelpPage() {
  return (
    <div className="mx-auto flex w-full max-w-6xl flex-col gap-4">
      <PageHeader
        eyebrow="帮助"
        title="开阳 KAIYANG · 使用帮助"
        description="开阳是一个多 Agent 自主渗透测试平台：规划者（planner）读态势派意图，执行者（worker）逐条验证并写回事实，发现、证据、流量与命令全程留痕，最后一键出中文报告。本页按「上手 → 模块 → 配置 → 排障」组织，左侧目录可跳转。"
        actions={
          <>
            {[
              "任务范围 task_scope = 唯一授权边界",
              "凭据进保险库，接口只回掩码",
              "全部命令与流量可回看",
              "报告：中文 docx",
            ].map((t) => (
              <Badge key={t} variant="outline" className="font-normal">{t}</Badge>
            ))}
          </>
        }
      />

      <Alert>
        <ShieldCheckIcon />
        <AlertTitle>授权边界（先读这一条）</AlertTitle>
        <AlertDescription>
          只对<strong>书面授权</strong>范围内的资产测试；任务范围（task_scope）就是授权边界，范围外资产必须先「纳入范围」经人工审批。
          凭据只进保险库、取值写审计；高危动作（起 C2/监听、载荷生成、部署隧道、执行会话命令）默认仅管理员。
          严格出口开启后目标流量不会从真实 IP 直连漏出。不要把平台生成的载荷投递到未授权目标。
        </AlertDescription>
      </Alert>

      <div className="grid gap-4 lg:grid-cols-[190px_1fr]">
        {/* 目录 */}
        <nav className="top-4 hidden h-max flex-col gap-1 self-start lg:sticky lg:flex">
          {NAV.map((n) => (
            <a key={n.id} href={`#${n.id}`}
              className="text-muted-foreground hover:bg-muted hover:text-foreground flex items-center gap-2 rounded-md px-2 py-1.5 text-xs transition-colors">
              <n.icon className="size-3.5" />
              {n.label}
            </a>
          ))}
        </nav>

        <div className="flex min-w-0 flex-col gap-4">
          {/* 快速开始 */}
          <Section id="start" title="快速开始（10 分钟）" icon={TerminalIcon}>
            <div className="grid gap-3 sm:grid-cols-2">
              {FLOW.map((s) => (
                <div key={s.title} className="rounded-lg border p-3">
                  <div className="mb-1 flex items-center justify-between gap-2">
                    <span className="font-medium text-sm">{s.title}</span>
                    <Button asChild size="sm" variant="ghost" className="h-7 px-2">
                      <Link href={s.href}>{s.action}</Link>
                    </Button>
                  </div>
                  <p className="text-muted-foreground text-xs leading-relaxed">{s.body}</p>
                </div>
              ))}
            </div>
            <p className="text-muted-foreground text-xs">
              首次安装后还要做两件可选但强烈建议的事：①「系统 → 宿主环境」一键装缺失工具（nmap/nuclei/httpx 等）；
              ②「系统 → 资产测绘 API」填 FOFA/Hunter/Quake 的 key，之后所有任务共用，不用每条任务现填。
            </p>
          </Section>

          {/* 角色 */}
          <Section id="roles" title="角色与权限" icon={ShieldCheckIcon}>
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead className="w-24">角色</TableHead>
                  <TableHead>能做什么</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {ROLE_ROWS.map((r) => (
                  <TableRow key={r.role}>
                    <TableCell className="font-mono text-xs">{r.role}</TableCell>
                    <TableCell className="text-muted-foreground text-xs">{r.desc}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
            <p className="text-muted-foreground text-xs">
              未映射的接口默认只有 admin 能访问——新增页面时如果忘了配权限，是「打不开」而不是「谁都能开」。
              登录、审批、配置变更、高危工具执行都会写审计；审计里不记录密码与 Key。
            </p>
          </Section>

          {/* 任务与执行 */}
          <Section id="workflow" title="任务与执行" icon={WorkflowIcon}>
            <div className="grid gap-2 md:grid-cols-2">
              <Module name="任务" href="/function/tasks" points={[
                "新建时选场景分类，分类决定默认模板与是否开启意图审核（内网渗透/权限提升/漏洞利用默认开）。",
                "任务详情：概览、测试资产、意图看板、会话、发现、流量、工具执行、轨迹、报告。",
                "「规划纠偏」可调优先级、暂停/恢复待领意图、纠正或终止运行中意图；planner 仍是唯一意图写者。",
              ]} />
              <Module name="意图审核（人在环）" points={[
                "审核开启时 planner 只能提交 add_review_intent，意图先进 proposed 池。",
                "可人工批准/驳回/修订，也可开「自动处置」让预审 Agent 先过一遍。",
                "所有审批带版本号（CAS），并发修改会 409 而不是覆盖。",
              ]} note="审核开启后 add_intent 会被硬拒绝——这是设计，不是 bug。" />
              <Module name="模板库与提示词" href="/system/templates" points={[
                "任务描述模板（task_templates）与提示词模板（planner_templates / worker_templates）是两套东西。",
                "提示词四级链：任务快照 > 全局覆盖 > 模板库默认 > 内置默认。",
                "内置了 ARTEX 0.4.8 的规划者/执行者提示词，可在模板库选用，也可在 Agent 编辑器一键套用。",
              ]} note="模板引用的是 ARTEX 的工具语义，套用前请核对本平台工具清单。" />
              <Module name="运营指令" href="/system/settings" points={[
                "管理员写一段策略文本，追加到执行面/对话 Agent 的系统提示尾部（planner/goals 不注入）。",
                "只做运营策略注入与角色标记消毒；保存时会做乱码检测（含替换字符直接拒绝）。",
              ]} note="这段文本会进每个执行 Agent 的提示词，写坏了影响面很大，改动前先想清楚。" />
              <Module name="工具执行与轨迹" href="/function/tasks" points={[
                "工具执行页汇总每个 Agent 的每次命令调用与输出；轨迹页按会话合并看全过程。",
                "任务级后台作业（job_*）与共享脚本（save_script/run_script）让长扫描跨意图存活。",
              ]} />
              <Module name="流量与证据" href="/function/traffic" points={[
                "录制代理抓到的每条请求响应可回看；超大正文字段用 blob 分段取。",
                "证据附件（截图/样本/日志）随报告导出，报告里用 artifact:<id> 引用。",
              ]} note="捕获关闭时流量工具不存在（不是坏了）；录制与严格出口是两件事。" />
            </div>
          </Section>

          {/* 资产与测绘 */}
          <Section id="asset" title="资产与测绘" icon={RadarIcon}>
            <div className="grid gap-2 md:grid-cols-2">
              <Module name="资产总览" href="/function/assets" points={[
                "按类型分页（根域/子域/IP/服务/应用/接口），支持 DSL 查询。",
                "工具栏「企业」下拉：按企业筛选，列表与导出同一过滤条件，可与 DSL 组合。",
                "「导出 CSV」按当前筛选导出（UTF-8 BOM，Excel 打开中文不乱码）；企业行可单独导出该企业全部资产。",
                "任务详情「测试资产」页也能导出，范围是 task_id + 当前分类 + DSL。",
              ]} />
              <Module name="资产测绘 API（FOFA / Hunter / Quake）" href="/system/settings" points={[
                "在「系统 → 系统配置 → 资产测绘 API」填 key，全平台共用；保存后可点「测试」用一条最小查询验活。",
                "Agent 用 asset_map_search 工具查询，由平台进程代查——key 不会进模型上下文，也不会进 Bash 环境。",
                "查到的资产要用 insert_assets 登记，才算进入任务范围。",
              ]} note="测绘平台按次计费；提示词里已要求先想清楚查询串再查。" />
              <Module name="综合备案查询（网站 / APP / 小程序）" href="/system/settings" points={[
                "在「系统 → 系统配置 → 资产测绘 API → 综合备案查询」填服务地址与 API Key（默认镜芯 API 端点），可点「测试」验活。",
                "Agent 信息收集默认调用 icp_filing_search，按企业名/域名/备案号一次查 web+app+mapp 三类并登记进资产图（应用标签页）。",
                "未配置 key 时工具会明确提示；不影响 FOFA/Hunter/Quake 与其它收集技能。",
              ]} note="备案结果只是资产线索，不是漏洞结论；APP/小程序入库为「应用」类型。" />
              <Module name="企业分类" points={[
                "企业（company）是资产的归属维度，可设资产范围（scope）与 ICP 自动归属。",
                "企业列表支持编辑范围、追加范围、删除（可选连带删资产）。",
                "资产页企业下拉与导出都基于 company_id，适合「按甲方面向交付」。",
              ]} />
              <Module name="漏洞情报" href="/system/vulnintel" points={[
                "CVE/KEV/EPSS 与 POC 检索；nuclei 模板树首次使用会自动 clone（约 1.4 万模板）。",
                "worker 识别组件版本后用 search_vulns/get_vuln 查已知漏洞，避免模型现编 payload。",
              ]} />
            </div>
          </Section>

          {/* 内网作战 */}
          <Section id="intranet" title="内网作战（会话 / 隧道 / 跳板 / 反弹）" icon={NetworkIcon}>
            <div className="grid gap-2 md:grid-cols-2">
              <Module name="内网会话" href="/intranet" points={[
                "登记 WebShell（PHP/JSP/命令马/加密马）：先发无害探针判型，成功才落库；密钥进保险库。",
                "会话操作全部校验 task_scope；执行前资产必须在本任务范围内。",
                "目标 exec 全禁时会探测 LD_PRELOAD 绕过（mail()+putenv() 可用时），结论写进会话备注。",
              ]} note="会话登记不交给 Agent，避免模型凭空造会话。" />
              <Module name="隧道" href="/intranet" points={[
                "经立足点部署 chisel / suo5，建 SOCKS 或端口转发；部署前校验会话归属与 scope。",
                "探测通过才标 alive；任务结束或链路断开可 teardown 回收，远端进程一并清理。",
                "任务级 MITM 代理会自动把上游切到最新 alive 的隧道，工具不用单独配代理。",
              ]} />
              <Module name="VPS 跳板" href="/system/settings" points={[
                "系统 → 系统配置 → VPS 跳板：登记自控 VPS（SSH 私钥/口令由平台托管，接口只回掩码）。",
                "Agent 用 vps_exec 在跳板上起 frps、起监听、当出口——比在目标机硬开端口稳，也不暴露平台 IP。",
                "首次连接记录主机密钥指纹（TOFU），之后不一致直接拒绝，防中间人冒充跳板。",
              ]} note="服务器重装后指纹会变：确认无误后删掉 data/vps_known_hosts 对应行再连。" />
              <Module name="反弹 shell handler（penelope）" points={[
                "Agent 用 reverse_listen（或 /api/reverse/listen）在平台侧起受管监听，返回 bash/python/nc 回连 payload。",
                "目标回连后 10 秒内自动进会话台账（kind=reverse），可直接 session_exec 操作。",
                "默认只绑 127.0.0.1：目标直连回连要显式 iface=0.0.0.0 或网卡 IP；用完停监听，会话会如实标 dead。",
              ]} note="penelope 是第三方 GPL-3.0 组件，已随安装包分发；换版本用 KAIYANG_PENELOPE_PATH 指向。" />
              <Module name="越界审批与交接" points={[
                "发现范围外网段时先登记 pending_scope，/24、/48 自动聚合，人工批准后才写进 task_scope。",
                "拿到立足点可按资产开子任务（/32），同资产自动去重。",
              ]} />
              <Module name="载荷实验室" href="/system/payload-lab" points={[
                "模板生成（PHP/JSP/ASPX/JSPX/ASMX-SOAP/Python/PowerShell/Shell）+ 编码链（base64/hex/xor）+ 哈希 + 本地静态自检。",
                "生成走审批；自检只做静态扫描，不等于免杀结论。",
              ]} />
            </div>
          </Section>

          {/* WAF 对抗与武器库 */}
          <Section id="arsenal" title="WAF 对抗与内置武器库" icon={CrosshairIcon}>
            <div className="grid gap-2 md:grid-cols-2">
              <Module name="WAF 自动识别与绕过矩阵" points={[
                "每次 Bash 输出都会被判一次：13 类厂商指纹（Cloudflare/Akamai/Imperva/F5/AWS/阿里云/腾讯/安全狗/360/ModSecurity…）+ 8 类拦截形态（挑战页/限流/IP 封禁/验证码/拦截页…）。",
                "命中拦截时，下一轮对话会自动收到「本次判定 + 从第几条开始 + 可执行命令矩阵」——每条只改一个变量（TLS 指纹/UA/编码/方法/出口/协议），不需要你自己再猜。",
                "同一条命令连续被拦 3 次会判硬封，改为给换层路径（换入口/换协议/换层/换载体/换时序/换同类资产），避免在同一入口耗尽预算。",
                "矩阵是按次回灌的，不占常驻提示词；正常响应零开销。",
              ]} note="矩阵给的是「可执行的下一步」，不是保证；目标规则更新后仍可能失效，失效就按换层路径走。" />
              <Module name="内置武器库（离线）" points={[
                "四个检索工具：kb_weapon（40,803 条武器：产品/类型/CVE → 现成利用路径）、kb_nuclei（11,096 条模板：tag/关键词 → -t 路径）、kb_msf（5,057 个 Metasploit 模块：kind/关键词 → use 路径）、kb_payload（6,693 条 payload 弹药，正文按需取）。",
                "规划者与执行者都绑定了这四个工具；提示词里明确「先查库再动手，不要靠记忆编 CVE 编号和路径」。",
                "查不到时工具会返回换词提示（泛微→weaver/ecology、用友→yonyou、通达→tongda），不要查一次空就放弃。",
                "库里的 path/pre 是线索不是结论：必须实测，404/403 就换条目。",
              ]} note="数据是随二进制内嵌的离线库；规模可用 GET /api/kb 查看。" />
            </div>
          </Section>

          {/* 交付 */}
          <Section id="deliver" title="发现、证据与报告" icon={BookOpenIcon}>
            <div className="grid gap-2 md:grid-cols-2">
              <Module name="发现" href="/function/findings" points={[
                "只有真实触发并拿到可复现证据才算 confirmed；「版本匹配 CVE」不是漏洞。",
                "支持复审（retest）：自动带验证清单与证据要求，复审结论回写状态。",
              ]} />
              <Module name="证据附件" points={[
                "截图/样本/日志落盘登记，随报告导出；报告里用 artifact:<id> 引用。",
                "工作区目录不能通过接口读取报告与证据目录（权限隔离）。",
              ]} />
              <Module name="报告" href="/system/reports" points={[
                "中文 docx：封面、人员、CVSS、章节叙述、复现步骤、截图、流量正文。",
                "异步生成 + 状态轮询；旧的同步导出仍保留。",
                "报告设置（模板/Logo/人员/CVSS）在「系统 → 报告」。",
              ]} note="状态为 ignored/duplicate/risk_accepted 的发现默认不进报告，可在导出时确认。" />
            </div>
          </Section>

          {/* 系统配置 */}
          <Section id="config" title="系统配置" icon={ServerIcon}>
            <div className="grid gap-2 md:grid-cols-2">
              <Module name="系统配置总览" href="/system/settings" points={[
                "流量捕获与保留策略、并发上限、峰谷调度、预算、运营指令、资产测绘 API、VPS 跳板、工具可见性、资源自适应。",
                "资源自适应：按容量给 worker/作业/扫描计划；可切手动覆盖。",
              ]} />
              <Module name="LLM 与额度" href="/system/llm" points={[
                "多配置、按 Agent 绑定、故障转移；思考强度可按 Agent 覆盖。",
                "额度卡片按预设识别供应商模板，令牌只存保险库。",
              ]} />
              <Module name="宿主环境" href="/system/hostenv" points={[
                "一键安装/体检宿主工具（nmap/nuclei/ffuf/chisel/suo5 等），带钉版清单与 SHA256。",
                "缺工具时任务会提示去这里装，而不是让 Agent 现编替代方案。",
              ]} />
              <Module name="出口与代理" href="/system/proxypool" points={[
                "代理池、Clash 节点、严格出口；严格模式下无可用出口会失败而不是直连。",
                "录制代理与出口代理是两条链路，别混为一谈。",
              ]} />
              <Module name="MCP / 工具 / Skill" href="/system/mcp" points={[
                "MCP 预设一键接入（FOFA、Quake、Censys、Playwright…）；自定义 MCP 支持 stdio/http。",
                "工具可见性按 Agent 控制；Skill 是写进提示词的方法论，不是可执行代码。",
              ]} />
              <Module name="用户与审计" href="/system/rbac" points={[
                "管理员建号、分配角色、强制改密。",
                "审计可按类别/结果筛选；viewer 不可读。",
              ]} />
            </div>
          </Section>

          {/* FAQ */}
          <Section id="faq" title="常见问题" icon={CircleHelpIcon}>
            <div className="space-y-2">
              <Faq q="页面提示「尚未配置 LLM」或模型一直报错">
                系统 → LLM 添加并激活配置；Base URL 要带 /v1（OpenAI 兼容），模型名区分大小写。
                持续失败看「日志」里的错误分类：鉴权、限流、上下文超限、网络代理各不相同。
              </Faq>
              <Faq q="任务建了但一直不推进">
                三种常见原因：①没开「自主推进」；②planner 在等待正在跑的意图（正常，等图更新）；
                ③审核开启且意图都在 proposed 池没人批。去意图看板看状态，需要时人工批准或在规划纠偏里放宽。
              </Faq>
              <Faq q="资产里有别人的域名 / 扫到了范围外">
                那多半是页面上顺手看到的 CDN、JS 外链、证书 SAN。它们不是目标：不要派意图去探。
                确实必须测（例如目标自建网关）时用 add_task_scope 显式纳入，由人审批。
              </Faq>
              <Faq q="导出的 CSV 中文乱码 / 用 Excel 打开错列">
                导出带 UTF-8 BOM，Excel 直接双击即可。如果仍乱码，多半是用了旧版本或被 WPS 的导入向导改了编码；
                用「数据 → 从文本/CSV」并选 UTF-8 也能打开。
              </Faq>
              <Faq q="资产测绘查不到东西 / 报额度不足">
                先在「系统配置 → 资产测绘 API」点「测试」：能查到说明 Key 与额度正常，问题在查询串语法；
                FOFA 与 Hunter 语法接近（domain=&quot;x.com&quot;），Quake 要它自己的 DSL（domain: &quot;x.com&quot;）。
              </Faq>
              <Faq q="信息收集没有小程序 / APP 资产">
                确认「系统配置 → 资产测绘 API → 综合备案查询」已填服务地址与 API Key，并点「测试」通过；
                Agent 信息收集会默认调用 icp_filing_search 查网站、APP、小程序三类，登记后出现在资产页「应用」标签。
              </Faq>
              <Faq q="会话执行提示「目标禁止 shell 命令执行」">
                目标的 disable_functions 把 exec 系全禁了。平台会自动探测 LD_PRELOAD 绕过（需要 mail()+putenv() 可用），
                探测结论在会话备注里；绕过不可用时改用 session_read/session_write 读写文件。
              </Faq>
              <Faq q="反弹监听起不来 / 目标回连不上">
                看三处：①「反连地址」要能被目标访问（NAT/VPS 场景在 VPS 跳板里配置回连主机）；
                ②iface 默认 127.0.0.1，目标直连要改 0.0.0.0 或网卡 IP；③本机防火墙/云安全组放行该端口。
              </Faq>
              <Faq q="代理池显示全部不可用">
                看「系统 → 代理池」的最近错误与熔断剩余；健康检查目标可改。保存代理池不会清熔断状态；
                录制代理没起来时出口会自动回退池/全局，严格模式下没有可用出口会失败而不是直连。
              </Faq>
              <Faq q="报告里缺某个发现">
                报告按状态过滤：ignored / duplicate / risk_accepted 默认不收录；确认状态是 confirmed 后再看。
              </Faq>
              <Faq q="被 WAF 拦了，模型还在反复试同一个命令">
                正常情况下平台会在命中拦截后的下一轮直接给出绕过矩阵（按次回灌），并提示从第几条开始试；
                如果模型仍重复同一命令，说明它忽略了回灌消息——在规划纠偏里点一下「纠正」或直接给它一句
                「按拦截回灌的矩阵走，别重试原命令」。同一条命令被拦 3 次后平台会改为给换层路径。
              </Faq>
              <Faq q="武器库里查不到目标产品">
                换同义词再查一次（泛微→weaver/ecology、用友→yonyou、通达→tongda、致远→seeyon），或只用核心产品名；
                仍无条目就说明未收录，回到通用侦察，不要凭记忆编 CVE 编号或利用路径。
              </Faq>
              <Faq q="页面某个按钮点了 403">
                角色不够。高危能力（C2、载荷、系统配置、用户管理、VPS、测绘 Key）只对 admin 开放；
                需要时找管理员提权，而不是换个账号重试。
              </Faq>
            </div>
          </Section>

          {/* 运维 */}
          <Section id="ops" title="运维与排障" icon={DatabaseIcon}>
            <div className="grid gap-2 md:grid-cols-2">
              <Module name="服务与端口" points={[
                "systemd 服务 kaiyang（守护脚本 start.sh），默认监听 :8787，录制代理 :8788。",
                "页面「一键更新」通过退出码 75 让守护脚本重拉；更新失败会回滚并保留旧二进制。",
                "升级：重跑 install.sh（会先停服务再覆盖二进制，装完自动重启），或页面一键更新。",
              ]} />
              <Module name="数据与备份" points={[
                "数据都在 <安装目录>/data：PostgreSQL 连接在 config.json，jwt.key 别丢。",
                "知识库包解在 data/artex-kb（首次启动自动导入）、tgsec 知识源在 redteam/kb-tgsec。",
                "备份建议：数据库 dump + data 目录 + config.json/jwt.key。",
              ]} />
              <Module name="自检与日志" points={[
                "命令行 kaiyang doctor 检查数据库/端口/工具/权限等常见故障。",
                "页面「系统 → 日志」按类别看错误；工具执行失败会带原始输出。",
                "MCP/Skill 不生效先看 Agent 绑定与工具可见性，再看 MCP 连接状态。",
              ]} />
              <Module name="性能与容量" points={[
                "仪表盘「系统资源」实时看 CPU/内存/磁盘与一分钟走势；内存持续上涨优先怀疑大输出工具。",
                "资源自适应可限制 worker 数与作业并发；任务多时先看并发上限而不是加机器。",
                "磁盘吃紧先清流量录制与旧报告，再考虑迁移 data 目录。",
              ]} />
            </div>
          </Section>

          <p className="flex items-center gap-1 text-muted-foreground text-xs">
            <TerminalIcon className="size-3.5" /> 更细的部署与升级说明见仓库 `docs/部署手册.md`；接口与数据模型见 `docs/` 其余文档。
          </p>
        </div>
      </div>
    </div>
  );
}
