# MGBX /uc/p/code/url 匿名下发已掉签未注册的注册落地域（可抢注接管注册跳转）

## 0. 一句话判据
交易所用户中心开放接口 `GET /uc/p/code/url` **零凭据**返回
`{"code":0,"msg":"success","data":{"codeUrl":"https://kllmjdubv.nkje67unnipuhe.com/register/"}}`；
该域在注册局层**已无持有者**（Verisign WHOIS `No match`、RDAP 404、四个递归 NXDOMAIN），
且 CT 历史证书（`*.nkje67unnipuhe.com`，Amazon RSA 2048 M02，2025-03-14→2026-04-12）
与 Wayback 2025-03 的 `/register/<邀请码>` Megabit SPA 快照证明它曾是**官方注册落地域**。
⇒ 任何人可立即注册该域，在其上部署 `/register/` 同构克隆页，承接按此 URL 访问的注册流量。

## 1. 前置条件
- 零凭据、零 Cookie、零 token（该接口匿名可访问）。
- 出网 443/53/43。本机有系统代理/TUN → `curl --noproxy '*'`，否则响应与 DNS 结论都可能被中间层污染。
- 目标域名被 ISP 封锁时：走其 CDN 分发域 + `Host` 头，或源站 IP 直连加 `-k`。
- **只读取证**：不注册域名、不在目标域托管内容。

## 2. 复现请求

### 2.1 取配置（基线）
```http
GET /uc/p/code/url HTTP/1.1
Host: www.mgbx.com
version: 1.6.5
platform: web
tenantId: 4
lang: en
```
```http
HTTP/1.1 200
{"code":0,"msg":"success","data":{"codeUrl":"https://kllmjdubv.nkje67unnipuhe.com/register/"}}
```

```bash
# CDN 分发域绕 ISP 域名封锁（Host 头必须与后端站点一致）
curl -sS --noproxy '*' 'https://dhn6190dw6kjc.cloudfront.net/uc/p/code/url' \
  -H 'Host: www.mgbx.com' -H 'version: 1.6.5' -H 'platform: web' -H 'tenantId: 4' -H 'lang: en'
# 源站直连复核
curl -sSk --noproxy '*' 'https://23.147.76.2/uc/p/code/url' \
  -H 'Host: www.mgbx.com' -H 'version: 1.6.5' -H 'platform: web' -H 'tenantId: 4'
```

### 2.2 恒定性验证（排除"单租户脏数据"）
对以下维度各采样一遍，返回值完全一致即说明是全局过期配置：
- `tenantId`: 0–10
- `platform`: web / android / ios / h5
- `lang`: zh / en / ja / ko
- 不带 `version` 头
- 另一白标直连域（同后端）

本目标共 44 次采样，全部返回同一 `codeUrl`。

### 2.3 域名是否可注册（三证齐全）
```bash
# ① 注册局 whois（.com 权威在 Verisign）
python3 - <<'PY'
import socket
d=b"nkje67unnipuhe.com\r\n"
s=socket.create_connection(("whois.verisign-grs.com",43),10)
s.sendall(d); buf=b""
while True:
    c=s.recv(4096)
    if not c: break
    buf+=c
print(buf.decode(errors="replace"))
PY
# 期望: No match for "NKJE67UNNIPUHE.COM".

# ② 注册局 RDAP（对照：自有域应 200）
curl -sS --noproxy '*' -o /dev/null -w 'cand=%{http_code}\n' https://rdap.verisign.com/com/v1/domain/nkje67unnipuhe.com
curl -sS --noproxy '*' -o /dev/null -w 'self=%{http_code}\n' https://rdap.verisign.com/com/v1/domain/mgbx.com
# 期望: cand=404  self=200

# ③ 多递归确认无委派/无解析（apex 与子域都查）
for r in 8.8.8.8 1.1.1.1 223.5.5.5 9.9.9.9; do
  for t in A AAAA NS CNAME SOA; do
    printf '%s %s: ' "$r" "$t"; dig +short @$r "$t" kllmjdubv.nkje67unnipuhe.com | tr '\n' ' '; echo
  done
done
# 期望: 全空 / status: NXDOMAIN
```

### 2.4 证明它曾是品牌业务域
```bash
# CT 历史证书
curl -sS 'https://crt.sh/?q=nkje67unnipuhe.com&output=json' \
 | jq -r '.[]|[.common_name,.issuer_name,.not_before,.not_after]|@tsv' | sort -u
# 期望: *.nkje67unnipuhe.com  Amazon RSA 2048 M02  2025-03-14  2026-04-12

# Wayback 注册页快照
curl -sS 'http://web.archive.org/cdx/search/cdx?url=kllmjdubv.nkje67unnipuhe.com/register/*&output=json&limit=20&collapse=urlkey'
# 期望: 2025-03 的 /register/d1QYFAaD、/register/FuNsBrql、/register/mWoxzF0N 等 200
# 取首页 HTML 看标题：
#   <title>Megabit - 比特币、以太坊以及竞争币等加密货币的交易平台</title>
# main chunk 内含 /register/:invite? 路由与 /uc/p/code/url API 常量
```

### 2.5 消费链（决定定级）
```bash
# 当前线上构建：228 chunk / 14MB，仅剩 API 常量，无调用点
grep -rl 'codeUrl' <frontend_dump> | head
# 历史 bundle（Wayback 归档 _app-*.js，2026-10-15）中存在实现：
#   t.getCodeUrl=function(){ ... _.Zd.get((0,r.Ol)().codeUrl) ... setCodeUrl }
# APK 包内（com.mgbx.global 1.6.5/1.6.3、com.mgbx.io 1.3.9）对 code/url、该域命中为 0
```
→ 结论：**条件性风险**。当前 web 构建不再主动调用，但历史前端/外部投放的邀请链接仍可能指向该 URL；一旦域名被抢注，历史链接与仍运行旧版前端的客户端即落入仿冒页。

## 3. 判据汇总
| 观测 | 结论 |
|---|---|
| 匿名 200 + `codeUrl` 指向非自有域 | 配置指向第三方落地域 |
| 全 tenant/platform/lang 一致 | 全局过期配置，非单租户脏数据 |
| WHOIS `No match` + RDAP 404 + 多递归 NXDOMAIN | 注册局层无持有者，任何人可注册 |
| CT 历史证书 + Wayback 品牌注册页快照 | 曾是官方注册入口 ⇒ 抢注即品牌仿冒 |
| 线上 bundle 无调用点、仅历史版本有 | 条件性风险，定 medium，勿夸大为"现将接管全部注册" |

## 4. 影响与边界
- 抢注者在 `/<register>/` 部署与 Megabit 同构的注册页，即可收集邮箱/手机号/密码/短信或邮件验证码/邀请码，并把"注册成功"的用户导流到仿冒充值页。
- 不涉及服务端直接读写；需要"域名被抢注"这一外部动作，且当前线上消费链不完整 ⇒ medium。
- 加固建议：把 `codeUrl` 指到自有域并加监控；对该域做防御性注册或加入抢注监控；清理前端/投放物料里的历史绝对 URL。

## 5. 失败时的常见原因
- **dig 空但 WHOIS 未过期**：只是子域记录被删，父域仍被持有 → 不可抢注，别误报。
- **NXDOMAIN ≠ 可注册**：必须补 WHOIS/RDAP；`clientHold` / `serverHold` 仍是持有状态。
- **RDAP 200 且 status=[active]**：域在手里，只能报"配置指向已失效域"，不能报接管。
- **拿不到真实响应（403/挑战页/重置）**：走代理或 SNI 不对，改 CDN 分发域 + Host 或源站 IP `--resolve`/`-k`。
- **whois 超时**：socket 直连 43 端口，别依赖本地 whois 客户端。

## 6. 溯源
- task#17 / finding_id=250（vuln_class=logic，verdict=verified，status=confirmed）。
- 2026-11-18 13:20–13:45 UTC，ARTEX 工作机 bash + curl/dig/whois(socket)/python3；CDN 通道 `dhn6190dw6kjc.cloudfront.net` + Host，源站 `23.147.76.2` 直连复核。
- 产物目录：`/opt/artex/data/tasks/17/i3740/jsall`（前端 chunk）、`/opt/artex/data/tasks/17/i4550`（静态比对）。
- 本次未注册域名、未托管任何内容。