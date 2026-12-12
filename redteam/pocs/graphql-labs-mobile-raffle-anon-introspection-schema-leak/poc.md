# GraphQL 移动端子图匿名内省：/<module>/mobile/graphql 逐子图独立

> 一句话：**web 与 mobile 是两套独立入口，mobile 侧也逐子图独立**。同一预发 host 上 raffle 的 mobile 入口内省全开，而 e-checks/companies 的 mobile 入口 403 —— 不能由一处推到另一处。

## 定位：这条补的是哪一块

- 通用打法（找 labs、多子图枚举、全量导出、阴性对照、代理假 200 陷阱）见 **kb 1147**（labs / 预发，`/<module>/web/graphql`）。
- 生产侧「内省开关逐子图独立、不可外推」的判据见 **kb 1154**（生产 e-checks/web 开放、companies/web code45）。
- kb 1154 同时记录过 `/e-checks/mobile/graphql`、`/companies/mobile/graphql` 均 **403**，容易被读成“mobile 入口都关”。本条是最直接的反例：**labs 上 raffle 的 mobile 入口完全开放**。所以 mobile 必须逐模块试，不能跳过。

## 前置

- 目标为模块化 / 联邦 GraphQL 网关，路径形如 `/<module>/web/graphql` 与 `/<module>/mobile/graphql`。
- 存在 labs / staging / dev 对等环境（子域 `graphql-labs.<域>` 一类）。
- 零账号 / 零 Cookie / 零 Token。
- 挂系统代理或代理池时**必须** `curl --noproxy '*'`（requests 用 `trust_env=False`），否则代理错误页会造出假 200/假 404 —— 本类第一误报源。
- 只做只读内省，不对预发/生产发送 `mutation`。

## 1) 移动端匿名可达性（30 秒，先于内省）

```bash
H=<GQL_LABS_HOST>
m=raffle
curl -sS --noproxy '*' -D hdr.txt -o intro.json -w '%{http_code}\n' \
  -H 'Content-Type: application/json' \
  --data '{"query":"{ __typename }"}' \
  "https://$H/$m/mobile/graphql"
```

实测回显：

```
HTTP/1.1 200
x-source: bb

{"data":{"__typename":"Query"}}
```

判读：200 + `__typename` 回 `Query` = 移动端该子图匿名可达；403/404 = 该模块不可达，**换下一个模块继续试**。

## 2) 一击判定内省开关

```bash
curl -sS --noproxy '*' -H 'Content-Type: application/json' \
  --data '{"query":"query I { __schema { queryType { name fields { name args { name type { name kind ofType { name } } } } } mutationType { name fields { name args { name type { name kind ofType { name } } } } } } }"}' \
  "https://$H/$m/mobile/graphql"
```

实测结果（匿名、无任何认证头）：

```
Query (5)
  raffleParticipations                                  # 无参
  raffleView(date: Date!)                               # 某日活动详情
  rafflePrizes(raffleId: ID!)                           # 奖品列表
  raffleStatus(balance: UInt64!)                        # 参与资格/状态
  raffleWinnerDetails(participationId: ID!)             # 中奖详情

Mutation (1)
  finishParticipation(participationId: ID!)             # 完成参与/领奖
```

| 现象 | 结论 |
|---|---|
| 200，`data.__schema.queryType.fields` 为数组 | 内省开启，进入 §3 |
| 200/400，`extensions.error.__schema.code = 45` / "Introspection is not allowed" | **该子图**已关，换模块，不要外推 |
| 403 / 404 | 路径或方法不对；GET 404 时改 POST 重试 |
| 200 但 body 是 HTML/代理页 | 代理未绕过，假阳性 |

## 3) 全量导出：24 个类型，抽奖链路契约

标准 IntrospectionQuery（`types{...FullType}` + `FullType` / `InputValue` / `TypeRef` 片段）POST 同端点，落盘后解析：

```bash
python3 - <<'EOF'
import json
s=json.load(open('introspection.json'))['data']['__schema']
print('types', len(s['types']))
for t in s['types']:
    if t['name'] in ('Query','Mutation'):
        print(t['name'], len(t['fields']), [f['name'] for f in t['fields']])
    if t.get('enumValues'):
        print('ENUM', t['name'], [e['name'] for e in t['enumValues']])
    if t.get('inputFields'):
        print('IN', t['name'], [f['name'] for f in t['inputFields']])
for t in s['types']:
    if t['name'] in ('Participation','Prize','RaffleStatus','RaffleView','WinnerDetails'):
        print('OBJ', t['name'], [f['name'] for f in (t.get('fields') or [])])
EOF
```

本环境抽到的契约（可直接作为打同名生产子图的字段级测试字典）：

```
Participation  { id, day, status }
Prize          { title, subtitle, imageUrl, name, description, stock }
RaffleStatus   { status, title, subtitle, buttonTitle }
RaffleView     { id, title, subtitle, minimumBalance, termsAndConditionsUrl }
WinnerDetails  { title, imageURL, description }
enum SessionType { COMPANY, NATURAL, ANY }
types 总数：24   指令：无特殊鉴权指令
```

要点：
- `raffleStatus(balance: UInt64!)` 把 `balance` 作为**客户端入参**传入 → 资格判定逻辑可能依赖客户端上报的余额，值得在生产同名子图上单独测（是否被服务端二次校验）。
- `raffleView(date: Date!)` 带日期参数 → 可枚举不同活动期配置（标题、门槛余额、条款 URL）。
- `raffleWinnerDetails(participationId: ID!)` 以自增/可猜 ID 为键 → 一旦某环境放行鉴权，即构成典型 IDOR 面。
- `finishParticipation` 是唯一写操作，**不要**在预发/生产盲发。

## 4) 阴性对照：确认只到契约层

```bash
curl -sS --noproxy '*' -H 'Content-Type: application/json' \
  --data '{"query":"{ raffleStatus(balance: \"0\") { status title subtitle buttonTitle } }"}' \
  "https://$H/$m/mobile/graphql"
```

实测回显：

```json
{"errors":[{"message":"No tenés permiso para realizar esta acción",
 "extensions":{"error":{"raffleStatus":{"code":111}},
 "tracking":{"service":"raffle","server_version":"raffle-v1.2.1"}}}]}
```

5 个 Query 根（`raffleStatus` / `raffleParticipations` / `raffleView` / `rafflePrizes` / `raffleWinnerDetails`）匿名**全部** `code111`。

判读：
- 全量 `code111` → 鉴权在 resolver 层生效，泄露止于契约层，按 `info-leak / medium` 记；报告明确写「未取得业务数据、未做状态变更」。
- 任一返回真实数据 → 另立「未授权数据访问」条目，严重度独立评估，不要混进本条。

`extensions.tracking.server_version = raffle-v1.2.1` 是服务自报构建号，写进报告，可用于比对已知漏洞与判断部署批次。

## 5) 为什么值得单独记

1. **纠正一个错误归纳**：kb 1154 记录过生产 `e-checks/mobile`、`companies/mobile` 403，若据此跳过 mobile，本例（labs `raffle/mobile` 全开）就会被漏掉。**web 与 mobile 是两套入口，mobile 侧还要逐模块试。**
2. **同 host 三个子图三种状态**：`companies/web` code45（关）、`e-checks/web` 开放、`raffle/mobile` 开放且 `e-checks/companies/mobile` 403 —— 配置漂移是常态，唯一可靠方法是枚举。
3. **完整业务链路形状**：参与资格（balance 入参）→ 奖品与库存 → 活动详情（门槛余额）→ 完成参与 → 中奖详情，一条链路的入参全在手里，是打生产同名子图最省时间的接口地图。

## 6) 失败常见原因

- 只探 `/<module>/web/graphql` 就收工，没试 `/<module>/mobile/graphql`。
- 看到某个模块 mobile 403 就外推全站 mobile 关闭，漏掉真正开放的模块。
- 未加 `--noproxy '*'` → 代理页假 200/假 404（最常见误判）。
- GET 探路径吃 404 就放弃（很多网关只在 POST 上路由）。
- WAF 按 Origin/Referer 拦 → 补正常 Origin，不要加攻击性指纹头。
- 把「内省 200」直接写成「数据泄露」，忽略阴性对照。

## 7) 处置建议

1. 对**每个子图 × 每个入口**（web / mobile）分别关闭 introspection，不要只关网关主入口或只关 web。
2. 移动端与 web 用同一套内省策略，不要两套配置漂移。
3. 从 GraphQL 响应 `extensions.tracking` 中剥离 `server_version` 等构建标识。
4. 领奖/抽奖类 `mutation` 加服务端幂等与归属校验；`participationId` 一类 ID 不要用可枚举自增值，或必须绑定当前用户。
5. 预发环境不要复用生产凭证体系与业务数据。