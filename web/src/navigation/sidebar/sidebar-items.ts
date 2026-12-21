import {
  Activity,
  Ban,
  BellRing,
  BookOpen,
  Bot,
  Brain,
  Bug,
  CircleHelp,
  ClipboardList,
  FileArchive,
  FileClock,
  FileCode2,
  FileText,
  FolderOpen,
  FolderSync,
  KeyRound,
  LayoutDashboard,
  type LucideIcon,
  MessageSquare,
  MonitorCog,
  Network,
  Package,
  Plug,
  Radio,
  RadioTower,
  ScrollText,
  Settings2,
  ShieldAlert,
  ShieldCheck,
  Sparkles,
  Target,
  Terminal,
  TerminalSquare,
  UsersRound,
  Waypoints,
  Wrench,
} from "lucide-react";

export type NavBadge = "new" | "soon";

export interface NavSubItem {
  id: string;
  title: string;
  url: string;
  icon?: LucideIcon;
  badge?: NavBadge;
  disabled?: boolean;
  newTab?: boolean;
  /** 需要的权限键；空=不受权限控制。 */
  perm?: string;
}

interface NavItemBase {
  id: string;
  title: string;
  icon?: LucideIcon;
  badge?: NavBadge;
  disabled?: boolean;
  newTab?: boolean;
  perm?: string;
}

export interface NavMainLinkItem extends NavItemBase {
  url: string;
  subItems?: never;
}

export interface NavMainParentItem extends NavItemBase {
  subItems: NavSubItem[];
}

export type NavMainItem = NavMainLinkItem | NavMainParentItem;

export interface NavGroup {
  id: number;
  label?: string;
  /** 分组强调色（开阳三色，保留给旧 Sidebar 样式兼容）。 */
  color?: "cyan" | "indigo" | "amber";
  /** 一级作战域图标；控制台 rail 用它，搜索分组忽略。 */
  icon?: LucideIcon;
  items: NavMainItem[];
}

// KAIYANG 9 个分组接入 POJUN ConsoleShell：每个分组即一个 rail 域，
// 域内全部页面进入顶部子导航 / 移动端底栏 / ⌘K 搜索。
// 路由保持不变；KAIYANG 独有路由（intranet / audit / credentials / diagnostics /
// rbac / reports / templates）全部保留入口。
export const sidebarItems: NavGroup[] = [
  {
    id: 1,
    label: "工作台",
    color: "cyan",
    icon: LayoutDashboard,
    items: [
      { id: "dashboard", title: "仪表盘", url: "/dashboard", icon: LayoutDashboard, perm: "dashboard:read" },
      { id: "chat", title: "对话", url: "/chat", icon: MessageSquare, perm: "task:read" },
    ],
  },
  {
    id: 2,
    label: "作战",
    color: "indigo",
    icon: Target,
    items: [
      { id: "tasks", title: "任务", url: "/function/tasks", icon: Target, perm: "task:read" },
      { id: "webshells", title: "WebShell 台账", url: "/system/webshells", icon: TerminalSquare, perm: "webshell:read" },
      { id: "intranet", title: "内网作战", url: "/intranet", icon: Network, perm: "task:read" },
      { id: "c2", title: "监听器 / C2", url: "/system/c2", icon: RadioTower, perm: "c2:read" },
      { id: "payload-lab", title: "载荷实验室", url: "/system/payload-lab", icon: Package, perm: "c2:read" },
    ],
  },
  {
    id: 3,
    label: "情报",
    color: "cyan",
    icon: ShieldCheck,
    items: [
      { id: "assets", title: "资产", url: "/function/assets", icon: Network, perm: "asset:read" },
      { id: "sync", title: "资产同步", url: "/function/sync", icon: FolderSync, perm: "asset:read" },
      { id: "findings", title: "发现", url: "/function/findings", icon: Bug, perm: "finding:read" },
      { id: "traffic", title: "流量", url: "/function/traffic", icon: Activity, perm: "traffic:read" },
      { id: "vulnintel", title: "漏洞情报", url: "/system/vulnintel", icon: ShieldCheck, perm: "vulnintel:read" },
    ],
  },
  {
    id: 4,
    label: "执行",
    color: "indigo",
    icon: Terminal,
    items: [
      { id: "commands", title: "工具执行", url: "/function/commands", icon: Terminal, perm: "task:read" },
      { id: "llm-records", title: "LLM 录制", url: "/function/llm-records", icon: Radio, perm: "llm:read" },
      { id: "workspace", title: "工作空间", url: "/function/workspace", icon: FolderOpen, perm: "workspace:read" },
      { id: "proxypool", title: "代理池", url: "/system/proxypool", icon: Network, perm: "proxy:read" },
      { id: "clash-nodes", title: "Clash 节点", url: "/system/proxypool/clash", icon: Network, perm: "proxy:read" },
      { id: "egress", title: "SSH 跳板", url: "/system/egress", icon: Network, perm: "config:read" },
    ],
  },
  {
    id: 5,
    label: "知识库",
    color: "amber",
    icon: BookOpen,
    items: [
      { id: "knowledge", title: "知识库", url: "/system/knowledge", icon: BookOpen, perm: "knowledge:read" },
      { id: "templates", title: "提示词模板", url: "/system/templates", icon: FileCode2, perm: "task:read" },
      { id: "reports", title: "报告管理", url: "/system/reports", icon: FileText, perm: "report:read" },
      { id: "skills", title: "Skill", url: "/system/skills", icon: Sparkles, perm: "skill:read" },
      { id: "tools", title: "工具", url: "/system/tools", icon: Wrench, perm: "tool:read" },
    ],
  },
  {
    id: 6,
    label: "智能",
    color: "cyan",
    icon: Brain,
    items: [
      { id: "llm", title: "LLM", url: "/system/llm", icon: Brain, perm: "llm:read" },
      { id: "agents", title: "Agent", url: "/system/agents", icon: Bot, perm: "agent:read" },
      { id: "agent-chain", title: "全链路", url: "/system/agents/chain", icon: Waypoints, perm: "agent:read" },
      { id: "mcp", title: "MCP", url: "/system/mcp", icon: Plug, perm: "mcp:read" },
    ],
  },
  {
    id: 7,
    label: "安全",
    color: "amber",
    icon: ShieldAlert,
    items: [
      { id: "intercept", title: "拦截规则", url: "/system/intercept", icon: ShieldAlert, perm: "intercept:read" },
      { id: "asset-intercept", title: "资产拦截", url: "/system/intercept/assets", icon: Ban, perm: "intercept:read" },
      { id: "approvals", title: "拦截审批", url: "/system/intercept/approvals", icon: ClipboardList, perm: "intercept:read" },
      { id: "credentials", title: "内网凭据", url: "/system/credentials", icon: KeyRound, perm: "credential:read" },
      { id: "rbac", title: "用户与权限", url: "/system/rbac", icon: UsersRound, perm: "rbac:read" },
    ],
  },
  {
    id: 8,
    label: "运维",
    color: "amber",
    icon: MonitorCog,
    items: [
      { id: "logs", title: "日志", url: "/system/logs", icon: ScrollText, perm: "log:read" },
      { id: "audit", title: "审计日志", url: "/system/audit", icon: FileClock, perm: "log:read" },
      { id: "hostenv", title: "宿主环境", url: "/system/hostenv", icon: MonitorCog, perm: "hostenv:read" },
      { id: "diagnostics", title: "诊断包", url: "/system/diagnostics", icon: FileArchive, perm: "config:read" },
      { id: "notify", title: "通知推送", url: "/system/notify", icon: BellRing, perm: "notify:read" },
      { id: "settings", title: "系统配置", url: "/system/settings", icon: Settings2, perm: "config:read" },
    ],
  },
  {
    id: 9,
    label: "帮助",
    color: "indigo",
    icon: CircleHelp,
    items: [{ id: "help", title: "帮助", url: "/help", icon: CircleHelp }],
  },
];

// filterSidebarByPermissions 根据 /rbac/me 返回的权限集合过滤导航。
// permissions=null（加载中）时原样返回，避免首屏闪空。
export function filterSidebarByPermissions(groups: NavGroup[], permissions: Set<string> | null): NavGroup[] {
  if (!permissions) return groups;
  return groups
    .map((g) => ({
      ...g,
      items: g.items
        .map((item) => {
          if (item.subItems) {
            const subItems = item.subItems.filter((s) => !s.perm || permissions.has(s.perm));
            if (subItems.length === 0) return null;
            return { ...item, subItems } as NavMainItem;
          }
          if (item.perm && !permissions.has(item.perm)) return null;
          return item;
        })
        .filter((x): x is NavMainItem => x !== null),
    }))
    .filter((g) => g.items.length > 0);
}
