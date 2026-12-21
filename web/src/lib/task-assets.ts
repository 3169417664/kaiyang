import { tfNow } from "./i18n/now.ts";
import type { NewAssetType } from "@/lib/types";

const ASSET_TYPE_LABELS: Record<NewAssetType, string> = {
  app: tfNow("dashboard.asset.app", "应用"),
  endpoint: tfNow("assets.i001", "接口"),
  ip: "IP",
  root_domain: tfNow("dashboard.asset.rootDomain", "根域名"),
  service: tfNow("dashboard.asset.service", "服务"),
  subdomain: tfNow("dashboard.asset.subdomain", "子域名"),
};

const TASK_ASSET_SOURCE_LABELS: Record<string, string> = {
  agent: tfNow("lib.i028", "Agent 发现"),
  anchor: tfNow("lib.i029", "黑板锚点"),
  api: tfNow("lib.i030", "资产 API"),
  company: tfNow("lib.i031", "企业关联"),
  legacy: tfNow("lib.i032", "历史关联"),
  manual: tfNow("lib.i033", "人工加入"),
  system: tfNow("lib.i034", "系统关联"),
  task: tfNow("lib.i035", "任务初始化"),
};

export function taskAssetTypeLabel(type: NewAssetType): string {
  return ASSET_TYPE_LABELS[type];
}

export function taskAssetSourceLabel(source: string): string {
  return TASK_ASSET_SOURCE_LABELS[source] ?? source;
}
