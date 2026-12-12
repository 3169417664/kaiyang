# /v2/support/variants 的 allowlist_check 明文分支：零凭据判定运营方信任域白名单

## 0. 一句话结论

`POST https://<白标镜像域>/v2/support/variants`，body 为
`{"flow":"biz_domains_allowlist_check","domains":[...]}` 时，
**零 Cookie / 零 Token / 零 API Key / 零签名头**，返回**明文 JSON**：

```json
{"code":0,"data":{"<domain>":true},"detailMsg":"","error_code":"0","error_message":"","msg":""}
```

同一端点的其它任何 flow（含官方业务 flow、少 1 字符的 flow 名、随机 flow 名）一律返回
**base64 密文**并携带 `x-response-authorization` 响应签名头。
即：这是一个按 flow 名**精确值**分流的明文业务分支，可当「域名是否属运营方信任域」的判定 oracle 用。

---

## 1. 归属警告（定级/写报告前必读，别跳过）

本条目确认的是**镜像站侧的真实观察**，以下一点尚未闭合：

> `biz_domains_allowlist_check` 这个 flow 是否也存在于 OKX 官方 BFF（www.okx.com）？

两种截然不同的定性：

| 官方同 flow 的行为 | 正确的定性 |
|---|---|
| 官方 404 / 仅回密文 | 运营方自研代码叠加在官方网关后 → 「绕过 boss-iam-sdk 的 `x-response-authorization` 签名链路」成立 |
| 官方同样回明文白名单 | OKX broker API 的通用域名校验能力 → 缺陷应表述为「**broker 配置（站群域名白名单）零凭据可枚举**」，不能写「绕过签名」 |

闭合方法见 §8。在闭合之前，把"绕过 IAM SDK 签名"写成已证结论属于过度归因。
（同类教训：kb#28584 —— 镜像/白标站可疑缺陷必须先与被代理官方站做同 body A/B，逐字节同构即证否。）

---

## 2. 前置条件

- 能访问对端 443（该族站点前置 Kong/APISIX + 反爬挑战层，偶发挑战页需重试）。
- **必须 `curl --noproxy '*'` 直连**。走本机/平台 mitm 代理会改写响应，得到 502/000/空体 = 假阴性，这是该目标族最常见的坑。
- 串行间隔 ≥3s，只读 POST，**不要**拿来跑口令/爆破。
- 每次请求先确认响应不是反爬挑战页（≈8.2KB 且含 `alicfw_gfver` / `parm_0` / `onload="check()"` 即作废重试）。

---

## 3. 最小复现（3 发即可定性）

```bash
M='https://<白标镜像域>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 3.1 明文分支：期望 200 + application/json + 明文 data + 无 x-response-authorization
curl -sS -k --noproxy '*' --http2 -A "$UA" -D - \
  -H 'Content-Type: application/json' \
  -d '{"flow":"biz_domains_allowlist_check","domains":["www.<白标镜像域>"]}' \
  "$M/v2/support/variants"

# 3.2 对照分支：期望 200 + base64 密文 + 带 x-response-authorization
curl -sS -k --noproxy '*' --http2 -A "$UA" -D - \
  -H 'Content-Type: application/json' \
  -d '{"flow":"biz_domains_aggregate","scenarios":["GROWTH_UL"]}' \
  "$M/v2/support/variants"

# 3.3 空列表：期望 200 + 明文 {"code":0,"data":{},...}（约 80B），仍无签名头
curl -sS -k --noproxy '*' --http2 -A "$UA" -D - \
  -H 'Content-Type: application/json' \
  -d '{"flow":"biz_domains_allowlist_check","domains":[]}' \
  "$M/v2/support/variants"
```

实测体量参考（同一目标一刻内）：3.1 → 101B；3.2 → 300B；3.3 → 80B。

---

## 4. 判据（四条同时成立才可下结论）

1. **零凭据**：请求只带 UA + `Content-Type: application/json`，无 Cookie / Origin / Referer / Accept / Authorization，照样 200。
2. **明文且无签名头**：响应是业务 JSON（`code/data/msg` 信封），且**不含** `x-response-authorization`；而 §3.2 的对照 flow 必带该头。
3. **逐项真值，不是恒真回显**：一批里必须同时出现 true 和 false。实测样例：
   ```
   admin.<根域>=true, my.<根域>=true, <根域>=true
   internal=false, 127.0.0.1=false, localhost=false
   example.com=false, google.com=false
   ```
   若全部返回 true（或全部 false），说明拿到的是回显/兜底，判定作废。
4. **证伪对照**：无关外部域必须为 false。这一条是"白名单语义成立"的关键；缺它就只能说"接口回了个 JSON"。

---

## 5. 分支指纹（证明是按 flow 精确值分流）

同一端点、同一时刻、同一 UA 的 A/B/C/D 四组：

| flow 值 | 响应 | 签名头 |
|---|---|---|
| `biz_domains_allowlist_check` | 200 / 明文 JSON | 无 |
| `biz_domains_allowlist_chec`（少 1 字符） | 200 / 236B 密文 | 有 |
| `zzz_not_a_flow_<rand>` | 200 / 236B 密文 | 有 |
| `biz_domains_aggregate`（官方 flow） | 200 / 300B 密文 | 有 |

→ 不是"整个端点退化成了明文"，是 flow 名精确匹配命中了一条旁路分支。
这一组对照是排除"目标被改成调试模式"的最有力证据。

---

## 6. 匹配算法边界（顺带证明是手写实现，不是标准 DNS 库）

```
a.b.c.d.e.f.<根域>   → true     多级子域递归成立
<根域>.              → true     去尾点后仍匹配
www.<根域大写>       → false    大小写敏感，未做 toLowerCase 规范化
not<根域>            → false    不是 contains 裸匹配
<根域>.evil.com      → false    无后缀绕过
```

结论：**大小写敏感的后缀串匹配 + 去尾点**，未做 IDNA/Punycode 与 DNS 规范化。
实战含义：
- 想判定一个可疑域名是否属该站群，直接问它，不要自己在本地做规范化猜测；
- 大小写混写会得到假 false，别据此排除资产。

---

## 7. 影响面（拿它干什么）

1. **站群归属判定器**：任何新发现的域名，1 次请求即可判定是否属该运营方基础设施。零成本、无限速、无签名，适合放在 recon 流水线里做批量归因。
2. **钓鱼/仿冒基础设施聚类**：把候选域列表丢进去，true 的即为同运营方。
3. **横向目标筛选**：确认 `admin.` / `my.` 等前缀属于信任域后，可优先对这批子域做后续探测，而不必在全网盲扫。
4. **信任边界泄露**：暴露的是"运营方把哪些域视为内部/可信"的业务配置，直接支撑后续打点的目标排序。
5. 批量能力实测：单次 47 项一次返回（46 true / 1 false，随机子域 `zz…<rand>.<根域>` 亦为 true）。

---

## 8. 归属闭合（本条目遗留的必做步骤）

```bash
# 同 body 打官方同源，1 发即可（间隔 ≥3s，只读）
curl -sS -k --noproxy '*' --http2 -A "$UA" -D - \
  -H 'Content-Type: application/json' \
  -d '{"flow":"biz_domains_allowlist_check","domains":["okx.com"]}' \
  https://www.okx.com/v2/support/variants
```

判定矩阵：

- 官方 **404 / 405 / 密文族 / 结构不同** → 运营方自有代码面，本条按「自研分支绕过签名链路」定级；
- 官方 **同样返回明文 `{"okx.com":true}`** → 官方通用 broker 能力，降级表述为「broker 域名白名单配置零凭据可枚举」，严重度不变但归属改写；
- 官方返回明文但**域名判定结果不同**（例如只认 okx.com 不认运营方域）→ 说明白名单数据是 broker 侧配置，缺陷落在"配置读取无鉴权"，仍成立。

---

## 9. 失败时的常见原因（按命中率排序）

| 现象 | 原因 |
|---|---|
| 502 / 000 / 空体 | 走了代理。加 `--noproxy '*'`，并 unset `*_proxy` |
| 返回 ≈8.2KB HTML | 撞反爬挑战页，等几秒重试；不要把它当业务响应 |
| 302 跳 `/<locale>/...` | 该前缀未注册，被 SSR 兜底；先确认 `/v2/support/*` 前缀可达（`GET /v2/support/variants` 应 405） |
| 200 但全是密文 | flow 名拼错（大小写/下划线/少字符都会落回密文族），逐字符核对 `biz_domains_allowlist_check` |
| 全部返回 true | 可能命中了回显/兜底，补负控（`example.com`、`127.0.0.1`）验证 |
| 全部返回 false | 根域写错，或该 broker 的白名单确实不含它；先用目标自身域名做正控 |

---

## 10. 相关条目

- kb#28552 —— 同目标的 Kong 网关路由存在性五态枚举（本端点在其中的角色是"已注册 handler 的 405 探针"）。
- kb#28584 —— 镜像/官方同 body A/B 的定级前置方法论；该条目已证实本端点的**长度侧信道**属官方透传，与本条的**业务明文分支**是两件事，不要混为一谈。
- kb#28565 —— 同目标 `/priapi/v1/assistant/config` 的零鉴权 feature flag 泄露，同族"前缀白名单漏网"模式。