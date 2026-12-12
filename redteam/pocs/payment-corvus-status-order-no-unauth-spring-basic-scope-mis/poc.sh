#!/usr/bin/env bash
# Spring Boot 支付网关 鉴权覆盖遗漏 只读验证
# 用法: bash payment_corvus_status_unauth.sh payment.example.com 203.0.113.10 [orderNumber]
#   arg1 = Host/SNI（必须是被测支付域名的真实 FQDN）
#   arg2 = 该域名的源站 IP（绕前置 CDN）
#   arg3 = 可选，已知/猜测的订单号
set -u
HOST="${1:?need host}"; IP="${2:?need origin ip}"; ORDER="${3:-ARTEX-NONEXIST-$(date +%s)}"
CURL="curl -sk --noproxy * -m 25 --resolve ${HOST}:443:${IP}"

echo "=== 0) 对照组：同应用另一路径必须 401 ==="
$CURL -o /dev/null -D - "https://${HOST}/hdapp/00000000-0000-0000-0000-000000000000" \
  | grep -Ei '^(HTTP/|WWW-Authenticate)'
# 期望: HTTP/1.1 401 + WWW-Authenticate: Basic realm="Realm"
#        若这里也 200 ⇒ 整站无鉴权，本条目结论不适用（改判为全局未授权）

echo
echo "=== 1) 主语：无 Authorization 按订单号查询 ==="
$CURL -w '\n[HTTP %{http_code} / %{size_download}B]\n' \
  "https://${HOST}/corvus/status/${ORDER}"
# 期望: 200 + {"orderNumber":"...","transactionAmount":...,"cardholderName":...,
#             "cardholderSurname","cardholderAddress","cardholderCity","cardholderZipCode",
#             "cardholderEmail","cardholderPhone","cardholderCountry","cardDetails",
#             "approvalCode","acquirerCode","referenceNumber", ... }
#       不存在的单号: 200 但全部字段 null（无存在性遮蔽）

echo
echo "=== 2) 横向：同类匿名端点（应为同一模型） ==="
$CURL -o /dev/null -w 'status-applepay : %{http_code} %{size_download}B\n' \
  "https://${HOST}/corvus/status-applepay/${ORDER}"
$CURL -o /dev/null -w 'ino/status      : %{http_code} %{size_download}B\n' \
  "https://${HOST}/ino/corvus/status/${ORDER}"

echo
echo "=== 3) 周边只读端点 / 处理器存在性 ==="
$CURL -o /dev/null -w 'GET  /withdrawal-tax      : %{http_code} %{size_download}B\n' "https://${HOST}/withdrawal-tax"
$CURL -o /dev/null -w 'GET  /transaction-cost    : %{http_code} %{size_download}B\n' "https://${HOST}/transaction-cost"
$CURL -o /dev/null -w 'GET  /health-check/health-check : %{http_code} %{size_download}B\n' "https://${HOST}/health-check/health-check"
$CURL -X OPTIONS -o /dev/null -D - "https://${HOST}/corvus/deposit" | grep -Ei '^(HTTP/|Allow)'
# 期望 Allow: POST,OPTIONS —— 仅作线索，说明资金处理器已部署且不在鉴权链内；不要发 POST

echo
echo "=== 4) 契约对照：OpenAPI 全局声明了 basicAuth ==="
$CURL -o api-docs.yaml -w 'api-docs.yaml : %{http_code} %{size_download}B\n' "https://${HOST}/v3/api-docs.yaml"
grep -nE 'securitySchemes|basicAuth|/corvus/status|PaymentTransactionResponse' api-docs.yaml | head -20
# 判据强化: 契约里 security: - basicAuth: [] 是全局的，而实际 GET 无需凭据 ⇒ 服务端未落实

echo
echo "=== 判据汇总 ==="
echo "成立: 步骤0 = 401 (有鉴权机制) 且 步骤1 = 200 且 body 为完整 PII 模型"
echo "不成立: 步骤1 = 401/403 (已修) | 步骤0 = 200 (全局无鉴权, 另一类问题) | 步骤1 ≠ 200"

# 常见失败原因
# - 忘记 --resolve / 走 CDN: 命中 WAF 规则返回 403 + 约 5.6KB HTML, 不是端点关闭
# - 本机有系统代理: 响应变成代理页/502, 判定被污染 -> 必须 --noproxy '*'
# - SNI 与 Host 不一致: 网关按 vhost 分流, 落到默认站点 404
# - 用 GET 打 /corvus/deposit 等资金端点: 405, 别误判为鉴权生效