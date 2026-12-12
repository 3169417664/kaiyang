# cocos lobby 支付前端 chunk 明文暴露建单/置付/撤销/查单四叶调用封装与加密管线契约

> 来源：task#194 / finding_id=1832（verified / confirmed），2026-11-11。
> 手段：**纯静态**——读取匿名可取的 Vite chunk 做字符串定位，零 HTTP、零凭据、未触及任何账户数据。

## 0. 一句话 & 与既有条目的边界（先读，别重复推导）

前端把**支付四叶的调用封装**、**p4() 设备指纹请求头构造函数**、**两条任意 URL 明文透传封装**原样留在公开 chunk 里。任何人零凭据即可还原「用什么方法、带哪些头、加不加密」的完整传输契约——这是构造合法包的前置知识，本身不含密钥/凭据/订单数据。

与同族既有条目的分工：

| 既有条目 | 讲的是什么 | 与本节的关系 |
|---|---|---|
| kb#27414 / kb#27332 / kb#785 | 前端**硬编码 signKey** → 离线自签建单、真实落库 | 提供「签名」这一半；本节提供「信封」那一半，两者叠加才是完整能力 |
| kb#512（config_data.json） | 静态配置件解出 api_domain 与基础设施清单 | 提供后端入口；本节提供叶子路径与头契约 |
| **本节** | **信道契约**：POST-only、crypto.enable、p4 三头、Web-Version/Sign-key/UserId | 单独利用价值低（low），但缺了它，签好名也发不出合法包 |

## 1. 前置条件

1. 目标前端为 cocos lobby 系（Vite 构建，入口 `chunk-closure-startup.<hash>.js`，通常 1.5 MB 量级，未压缩未混淆）。
2. 静态资源域**匿名可读**：`GET /<前缀>/chunk-closure-startup.<hash>.js` → `200` + `text/javascript`。无需 Cookie、无需 token。
3. 本地 `python3` 或任意 grep 工具。
4. 网络：`curl -sk --noproxy '*'` 直连（本族经平台代理常见 TLS 握手失败 → 全阴性假结论），串行 ≥2s。
5. **chunk 文件名 hash 与字节偏移随构建轮换**：偏移一律现算，绝不硬编码（本次复读时文件比原记录长 1908 B，同一字符串索引已漂移 54 B）。

## 2. 取 chunk

```bash
API=https://js.pk177.win
curl -sk --noproxy '*' "$API/" -o idx.html
grep -oE '/(assets|js)/[^"]+\.js' idx.html | sort -u
# 取入口与 lazy chunk（本实例还可见 optimized-chunk-*.js 一族）
curl -sk --noproxy '*' "$API/<构建前缀>/chunk-closure-startup.<hash>.js" -o chunk.js
curl -sk --noproxy '*' "$API/<构建前缀>/optimized-chunk-member-interaction.<hash>.js" -o m.js
```

判据：`200` + `text/javascript` + `Content-Length ≈ 1.5e6`。

## 3. 四叶封装原文（逐字，照此判断方法与加密开关）

```js
NVe=e=>J.request({method:`post`,url:`/api/finance/pay/offlineOrderV4`,data:e,headers:{...p4()}})
PVe=e=>J.request({method:`post`,url:`/api/finance/pay/transferConfirmV2`,data:e})
FVe=e=>J.request({method:`post`,url:`/api/finance/pay/transferCancelV2`,data:e,headers:{...p4()}})
DVe=(e,t)=>J.request({method:`post`,url:`/api/finance/pay/orderInfoV2`,data:e,headers:{...p4()}},t)
```

读出来的四件事：

1. **方法固定 `post`**，请求体是「直传对象」（`data:e`），不是表单、不是加密串。
2. **没有 `crypto` 选项** ⇒ 走 `J.request` 的默认加密管线；对照第 6 节的 `crypto:{enable:!1}` 可知默认是**开**的，构造包时必须按默认信封处理。
3. `offlineOrderV4`（建单）、`transferCancelV2`（撤销）、`orderInfoV2`（查单）**显式注入 `p4()` 三头**。
4. **一致性差异（本轮独立复读新观察，需动态确认）**：`transferConfirmV2`（置付）的封装**没有** `headers:{...p4()}`，是同族四叶里唯一的例外。不能据此断言服务端不校验设备头（可能由全局请求拦截器统一注入），须用真实抓包/发包对照后再下结论。

## 4. p4() —— 请求头三件套的构造逻辑

```js
p4=()=>{var e;let t=Y(),{uuid:n}=xw();return{fingerprint:t.getFingerId,device_id:n,cache:(e=t.userInfos)!=null&&e.isDeviceFirstLogin?0:1}}
```

| 头 | 取值来源 | 语义 |
|---|---|---|
| `fingerprint` | `Y().getFingerId`（前端设备指纹 store） | 浏览器侧自算的设备指纹，**服务端只用它做关联**，客户端可自造 |
| `device_id` | `xw().uuid` | 本地持久化的设备 UUID |
| `cache` | `userInfos.isDeviceFirstLogin ? 0 : 1` | 首登设备为 `0`、非首登为 `1`（命名反直觉，实为「首登标记」而非缓存开关；此为读代码推断） |

要点：`p4()` 依赖 `userInfos`，**匿名态产出的三头与登录态不同**（通常 `cache:1`）。因此这类头**不是鉴权凭据**，只作设备风控信号；若服务端把某头当准入闸，必须用真实会话抓一次基线再对齐。

## 5. 跨 chunk 别名：从封装直达调用方，取真实 DTO 键名

入口 chunk 文末导出表：

```js
NVe as rs        // 建单封装被重导出为 rs
```

被谁消费（静态可 grep）：

```bash
grep -oE 'rs as [A-Za-z0-9_$]+' optimized-chunk-*.js
```

本实例结果：

| chunk | 别名 |
|---|---|
| optimized-chunk-member-interaction.\<hash\>.js | `rs as Rte` |
| optimized-chunk-home-lazy.\<hash\>.js | `rs as ro` |
| optimized-chunk-guest-interaction.\<hash\>.js | `rs as Gf` |
| optimized-chunk-security-center.\<hash\>.js | `rs as K`、`rs as o` |

用法：在对应 chunk 里定位别名调用点（如 `Rte(`），其**对象字面量的键名就是服务端真实 DTO 键**。这样不需要发包、不需要账号，即可把建单/置付/撤销的请求体字段名一次性抄全——比盲猜字段（同族常见 `money` 必须 string、`paymentid` 必须 number 这类类型陷阱）省掉大量 97B「解析包异常」。

## 6. 两条「任意 URL 明文透传」封装（原始素材，本轮未触发）

```js
kVe=(e,t)=>J.request({url:e,baseURL:`/`,method:`post`,data:t,headers:{...p4()}},
                      {error:{action:`silent`,checkResCode:!1},crypto:{enable:!1}})

MVe=(e,t,n)=>{var r;let i=Y();return J.request({method:`post`,url:e,baseURL:`/`,data:t,
  headers:{"Web-Version":xw().getHtmlTemplateVersion(),"Sign-key":n,
           UserId:String((r=i.userInfos)==null?void 0:r.username),...p4()}},
  {crypto:{enable:!1},error:{checkResCode:!1}})}
```

三点价值：

1. `url` 由**调用方自由传入**（第一个形参就是 url），`baseURL:'/'` ⇒ 传绝对 URL 时 axios 会用绝对 URL 覆盖 baseURL，构成**任意 URL POST 透传**原语。
2. `crypto:{enable:!1}` ⇒ 这两条**不发加密信封**，明文 JSON 直出。
3. `MVe` 额外带 `Sign-key`、`Web-Version`、`UserId`（注意 `UserId` 取的是 **username**，不是数字 uid）——是签名/多租户路由头的用法样本。

> 边界：本节只记录该原语**存在于生产 chunk 的字面量**，本轮未构造任何越界请求；要当 SSRF / 请求走私用，需另行在授权范围内验证，并注意 `baseURL:'/'` 是否被上层覆盖（静态原文是字面量，动态可能不同）。

## 7. 附录：同 chunk 内 `/api/finance/pay/*` 全量字面量（31 条，接口测绘起点）

```
offlineOrderV3 / offlineOrderV4            # 建单（V3/V4 两代并存，V3 更常被 WAF 放行）
transferConfirm / transferConfirmV2        # 置付
transferCancel  / transferCancelV2         # 撤销
orderInfo / orderInfoV2                    # 查单（注意键名：orderInfo 用 order_no，V2 用 orderNo）
orderListV3 / orderListV4                  # 订单列表（落单判据看 unpaidCount 0→1，勿看 total/list）
payListV4 / payListV5 / payplatformlistV3 / payplatformlistV4 / NOPayList
payTypeV4 / payTypeV5 / payTypeSetting / payCategoryChannelList / getPayChannel
getPayOrderFee / getPayOrderFeeV2 / calculateGift / refreshStatus / payInfos / delPayInfo / wallet
```

用途：先用 `payplatformlistV3`（明文 JSON）拿渠道三元组，再按第 3 节的封装对齐其余叶的路径与头，避免逐个试错。

## 8. 判据（怎样算命中）

同时满足即成立：

1. `GET <chunk url>` 匿名 `200` + `text/javascript`（**无 Cookie / 无 token**）。
2. 四个 `url:` 字面量明文可读，且 `method:` 均为 `post`。
3. `p4=()=>{` 原文可读，且能看出 `fingerprint` / `device_id` / `cache` 三个键。
4. `NVe as rs` 可 grep 到，且在其他 chunk 里能找到 `rs as <alias>` 消费点。

## 9. 影响边界（严格，不夸大）

- 泄漏的是**传输契约**：HTTP 方法、加密开关、请求头构造、头的取值口径。**不含**密钥、凭据、订单数据、余额。
- **单独不可利用**，故定 low；与「前端硬编码 signKey」叠加才构成完整能力。
- 本轮零发包、零凭据、未触及账户与资金。
- `kVe/MVe` 的任意 URL 透传原语**未触发**，不计为独立漏洞。

## 10. 失败时的常见原因

1. **抄了固定字节偏移**：换一次构建（甚至只是重新落盘）就全错。改 `s.find('offlineOrderV4')`。
2. **抓成 index.html**：首页只给路由与 chunk 清单，封装在 chunk 里。
3. **走了平台/本机代理**：该域 TLS 常断（curl rc=35 / code 000），一律 `--noproxy '*'`。
4. **只 grep `offlineOrder`**：V3/V4 两代并存，容易只看到 V3 就判「V4 不存在」；按第 7 节全量列表核对。
5. **把 `cache` 当成缓存开关**：它实际由 `isDeviceFirstLogin` 派生，语义是首登标记。
6. **把 `p4()` 当鉴权凭据**：它全部取自客户端本地量，可自造；服务端若真做闸，也是靠请求头重建而非验签（同族历史已多次证否「设备指纹不可伪造」的假设）。
7. **以为 `transferConfirmV2` 也必须带三头**：它的封装里确实没有，先按真实抓包对齐再断言服务端行为。

## 11. 复用清单（换站只需改这些）

`静态资源域` / `构建前缀` / `chunk hash` / `siteCode`。
同族判定：入口 chunk 名形如 `chunk-closure-startup.<hash>.js`，存在 `optimized-chunk-*` 一族，支付叶全在 `/api/finance/pay/*`，`p4()` 三头同名。5r.game（siteCode 3120）与本实例同模板同静态资源域，方法可直接平移，但**每个域都要重新取一次 chunk 现算**。