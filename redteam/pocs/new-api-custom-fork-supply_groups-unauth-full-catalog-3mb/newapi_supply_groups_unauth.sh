#!/usr/bin/env bash
# New API 定制 fork —— /api/supply_groups 未授权全量供货分组目录
# 前置：零账号/零 Cookie/零 Authorization；若本机有代理，全部请求必须 --noproxy '*'
# 用法：TARGET=example.com [SOURCE_IP=1.2.3.4] bash newapi_supply_groups_unauth.sh
set -u
TARGET="${TARGET:?need TARGET domain}"
RI=""
[ -n "${SOURCE_IP:-}" ] && RI="--resolve ${TARGET}:443:${SOURCE_IP}"
UA='User-Agent: curl/8'

# ---- 1) 匿名读取（主判据：HTTP 200 + JSON data.brands）
curl -sk --noproxy '*' $RI -H "$UA" \
     "https://${TARGET}/api/supply_groups" \
     -o anon.json -w 'anon  HTTP=%{http_code} SIZE=%{size_download}\n'

# ---- 2) 伪造 Bearer（证明接口不进 TokenAuth/UserAuth 链）
curl -sk --noproxy '*' $RI -H "$UA" \
     -H 'Authorization: Bearer sk-FAKEprobe000000000000' \
     "https://${TARGET}/api/supply_groups" \
     -o fake.json -w 'fake  HTTP=%{http_code} SIZE=%{size_download}\n'

# ---- 3) 阴性对照（同站管理语义接口必须 401/403，排除"整站放行"）
for p in /api/option/ /api/channel/; do
  printf '%-14s ' "$p"
  curl -sk --noproxy '*' $RI -H "$UA" -o /dev/null \
       -w 'HTTP=%{http_code} SIZE=%{size_download}\n' "https://${TARGET}${p}"
done

# ---- 4) 结构解析（组数量 + 组名样本，判断是否含内部单价/上游端点等其他敏感字段）
if command -v jq >/dev/null 2>&1; then
  jq -r '(.data.brands|length) as $n | "brands=\($n)"' anon.json 2>/dev/null
  jq -r '.data.brands[0].default_group_id' anon.json 2>/dev/null
  jq -r '.data.brands[0].group_ids[:8][]' anon.json 2>/dev/null
  jq -r '[.. | strings | select(test("supply-"))] | length | "supply-<hex> count=\(.)"' anon.json 2>/dev/null
else
  head -c 400 anon.json; echo
fi

# 判定：
#   anon 与 fake 同为 200 且字节数相同（动态字段可致 sha 不同）
#   且第 3 步 /api/option/ 与 /api/channel/ 为 401/403
#   => /api/supply_groups 单点漏挂鉴权，成立。
#
# 常见假阴性：
#   * 未加 --noproxy '*' —— 拿到代理页/改写响应；
#   * 返回 HTML 外壳（含 <!doctype html，几百字节）—— SPA 回落或 WAF 页，非命中；
#   * 上游官方 New API 无此路由 —— 404，本条目只适用定制 fork；
#   * 域名被调度到多实例 —— 用 --resolve 固定源站 IP 复核。
