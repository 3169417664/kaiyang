# playarc-ledger 鉴权委托链：任意非空 Bearer 即回显上游 urllib 异常原文

## 一句话
`GET /ledger/api/v1/<受保护路径>` 对 Authorization 头只做「是否非空」判定：
- 空 / 非 Bearer 方案 → 本地分支 `AUTHENTICATION_REQUIRED`（不泄露实现细节）
- 任意非空 Bearer → 转投上游身份服务校验，上游失败时把 **Python urllib 的未捕获异常原文**
  `HTTP Error 403: Forbidden` 原样回显给匿名客户端

由此可稳定读出三件事：
1. 本服务是 Python 实现、用 urllib 发 HTTP、异常未捕获即外抛；
2. 鉴权是**委托上游**（本服务只做代理），不是本地验签；
3. 上游对无效 token 返回 **403**（而非 401）——可用于指纹该上游身份服务。

泄露止于异常文本：无堆栈、无源码路径、无密钥。故定级 low，价值在于为后续选点
（打上游身份服务而不是打 ledger 本身）提供依据。

## 前置条件
- 零账号、零 Cookie、零 X-Api-Key
- 任意非空字符串当 Bearer（内容不影响结果）
- 直连（`curl --noproxy '*'`），走本地/平台代理会拿到代理错误页，造成假阴性或假阳性

## 复现（三步，缺一不可）

```bash
H=https://auth.<TARGET_DOMAIN>          # 例：https://auth.<主站域名>
P=/ledger/api/v1

# ---------------------------------------------------------------
# 0) 基线：无 Authorization → 稳定 AUTHENTICATION_REQUIRED 分支
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' -D - "$H$P/balance"
# 期望：HTTP/2 401
#       content-type: application/json; charset=utf-8
#       content-length: 72
#       {"error":{"code":"AUTHENTICATION_REQUIRED","message":"Bearer required"}}

# ---------------------------------------------------------------
# 1) 主判据：任意非空 Bearer → 上游 urllib 异常原文
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' -D - -H 'Authorization: Bearer garbage' "$H$P/balance"
# 期望：HTTP/2 401
#       content-length: 72
#       {"error":{"code":"INVALID_TOKEN","message":"HTTP Error 403: Forbidden"}}
#   ↑ message 里的 "HTTP Error 403: Forbidden" 是 urllib 的标准异常字符串

# ---------------------------------------------------------------
# 2) 200 分支对照：同前缀确有白名单健康端点
#    → 证明上面的 401 分叉是鉴权逻辑真实行为，不是全站统一拦截壳
# ---------------------------------------------------------------
curl -sS -k --noproxy '*' "$H$P/health"
# 期望：HTTP/2 200，自报实现与版本，字段形如
#   {"status":"ok","service":"<SERVICE_NAME>","version":"<VER>",
#    "deposit_address":"<REDACTED>","confirmations_required":6,"pa_per_eth":1000000}
#   注：deposit_address 为本站收款地址，复现时只需看字段存在，勿抄值
```

## 判据（三条同时成立才算命中）
1. 空 Authorization → `401 AUTHENTICATION_REQUIRED`，**字节数稳定**（如 72B）。
2. 任意非空 `Authorization: Bearer <随便什么都行>` → `401 INVALID_TOKEN`，且 message 为
   urllib 异常原文 `HTTP Error 403: Forbidden`（不是统一脱敏文案、不是本地签名错误）。
3. 同前缀存在 `200` 白名单端点（health 之类），且其响应体是业务 JSON 而非 SPA 兜底 HTML。

## 排除性对照（防止把别的洞误判成本条）
- **Basic 方案不进入校验分支**：`Authorization: Basic YWRtaW46YWRtaW4=` → 仍 `AUTHENTICATION_REQUIRED`。
  说明分叉条件是「是否 Bearer」而非「是否有 Authorization 头」。
- **token 内容无关**：分别试
  `Bearer http://127.0.0.1:1/`（SSRF 猜法）、`Bearer ../../etc/passwd`（穿越猜法）、
  `Bearer "a b"`（含空格）、`Bearer AAAAA…`（2000 字节）
  → 全部 401 且响应体**逐字节同形**。可据此排除「token 被当 URL 使用」的 server-side request validation。
- **404 对照**：换一个同前缀不存在的路径，应得到与上面不同的形态（非 401 业务体），
  以排除「任何路径都回同一个 401 壳」。

## 证伪条件（命中即本条不成立）
- 任意非空 Bearer 与空值的状态码/错误码完全一致（不存在 `INVALID_TOKEN` 分支）；
- message 是统一脱敏文案，不含 `HTTP Error 403: Forbidden` 这类上游异常原文；
- health 端点也 401（说明整体被前置网关注释掉了，不是本服务的鉴权逻辑）。

## 常见失败原因
- 响应是代理/网关错误页（407/502/HTML）：没加 `--noproxy '*'`，或目标前置有 Cloudflare 类边缘。
- 全站 401 且字节数一致：打到了前置统一鉴权层，未落到 ledger 服务本身（试 `-D -` 看 Server / 请求 ID 头区分）。
- 401 但 message 是 `Unauthorized` 之类：目标已改为本地验签或已做错误脱敏，本条失效。
- 请求被 TLS 断连（curl code=000）：边缘限速，放慢到 ≥3s/请求再试。

## 影响与后续
泄露面本身很低（low），但给出了明确的攻击选点：
- 上游身份服务对无效 token 回 403 → 与其他子域上同一上游服务的响应口径可做关联/归并；
- 本服务只做令牌转发 → 针对 ledger 的签名/解码类攻击大概率无效，预算应投到上游；
- 版本号（health 自报）→ 可直接与上游 release/changelog 做补丁差分。

## 取证记录
- 执行机：平台工作机，curl（Git Bash 环境），经平台代理出口直连，`-k` 忽略证书；
- 时间：2026-11-09 20:40–20:55 UTC；
- 该轮请求未落入 traffic 记录通道，上述命令可逐字复放。