# my.liyoc.com Cloudflare 源站 IP 暴露且无回源白名单（字节级同一性直证）

来源：task#238 / finding_id=3245（confirmed，medium）
目标：https://my.liyoc.com（CF 边缘）→ 源站 **216.106.186.112**
通用方法论基线：kb#27811（cf-origin-ip-exposure-origin-ca-cert-no-allowlist-generic）

## 1. 前置条件
- 目标走 Cloudflare；需先拿到候选源站 IP（crt.sh、历史 DNS、mail/cpanel/test 子域 A 记录、证书 SAN、FOFA cert）。
- 必须 `curl -sk --noproxy '*'` 直连源站（走代理会命中 CF 或改写出站）。
- 只读；不做任何写操作。

## 2. 三条判据（缺一不可）

### 2a 字节级同一性（最强判据）
```bash
# 边缘
curl -sk --noproxy '*' -A "$UA" -o edge.html -w 'edge %{http_code} %{size_download}\n' "https://my.liyoc.com/login"
sha256sum edge.html
# 源站（钉 IP + SNI）
curl -sk --noproxy '*' -A "$UA" --resolve my.liyoc.com:443:216.106.186.112 \
     -o origin.html -w 'origin %{http_code} %{size_download}\n' "https://my.liyoc.com/login"
sha256sum origin.html
cmp -s edge.html origin.html && echo IDENTICAL || echo DIFF
```
命中（本环境实测）：两边都是 `200 / 13802B`，sha256 同为
`436eade22f256604e2e81ea35865d2e7c6fe0e2d86c60e8d0f39989a94d9ca56` ⇒ 源站与边缘同一份应用。

### 2b 源站响应头无 CF 特征
```bash
curl -sk --noproxy '*' -D - -o /dev/null --resolve my.liyoc.com:443:216.106.186.112 "https://my.liyoc.com/login" | head -20
# 期望：Server: Apache ...；无 cf-ray / cf-cache-status / server: cloudflare
```

### 2c 明文 HTTP 也直接服务（可选加固）
```bash
curl -s -H 'Host: my.liyoc.com' -o /dev/null -w '%{http_code} %{size_download}\n' "http://216.106.186.112/login"
# 期望 200 + Apache，说明 80 端口同样绕过 CF
```

## 3. 端口面（同 IP）
```bash
for p in 80 443 2082 2083 2086 2087 2095 2096; do
  timeout 3 bash -c "</dev/tcp/216.106.186.112/$p" 2>/dev/null && echo "$p OPEN" || echo "$p closed"
done
```
实测：80 / 443 / 2082 / 2083 / 2086 / 2087 / 2095 / 2096 全 **OPEN**
⇒ cPanel/WHM 家族（2082/2083 webmail、2086/2087 WHM、2095/2096 webmail）在源站对外，可直接绕过 CF 的 WAF/挑战/速率限制。

## 4. 判据汇总
1. 源站与边缘**同 URL 同字节**（sha256 相等）+ 源站响应头无 `cf-ray`；
2. 明文 HTTP 直连源站也回同一应用；
3. cPanel 系端口在源站 OPEN（说明"回源白名单"确实没做，不只是 HTTP 层漏）。

## 5. 失败时的常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 源站 403/403 CF 页 | 该 IP 不是源站（可能是别的 CF 段）；换候选 |
| 源站 200 但 body 是默认站/其他域 | Host/SNI 不对：必须同时 `--resolve host:443:IP` 且 Host 为该域 |
| 握手失败 / 000 | 该 IP 只开 80；先试明文 HTTP |
| 字节不一致 | 可能命中了另一环境（staging）；换候选 IP 或换路径再比 |
| **只拿到 CF 的 52.x IP** | 你查的是当前解析；源站 IP 要从历史 DNS / 证书 / 子域旁路找 |

## 6. 影响与边界（如实）
- 成立：CF 前置的防护（WAF、Access、限速、人机挑战）对该域**可被整体绕过**，直连源站即可拿到未受保护的原站；cPanel 端口暴露进一步扩大攻击面（口令爆破面，但本条**未做**任何口令尝试）。
- 未做：未尝试 cPanel 登录、未做口令爆破；未探测源站其他端口（如 22/3306）。
- 收口建议（给防守方）：源站只放行 CF 回源段 + Authenticated Origin Pulls；关闭 cPanel 公网端口。