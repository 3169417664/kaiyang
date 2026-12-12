# cbkefu / inchat 白标客服网关 tourists/** 免鉴权读取（可直接照抄的复现模板）

## 前置条件
- 客服域 443/80 可达。前置 Cloudflare + 阿里云 WAF 对普通只读 GET 放行，无需绕。
- **零账号、零 Cookie、零 Token**。`/client/chatMessage/tourists/**` 是免鉴权白名单命名空间。
- 本机若配了系统代理，必须 `curl --noproxy '*'`（或 requests `Session.trust_env=False`）直连，否则代理挑战页会造出「假 200 / 假 JSON」。
- 找入口：一般不在主站。从主站 H5「在线客服/Call」链接、客服 iframe、301 跳转里取真实客服域（本族常见命名 `N.<brand>kefuN.com`）。

## 第 1 步：取租户键（可选，appName 也常可直接用品牌名）
```bash
curl -sk --noproxy '*' -H 'User-Agent: <UA>' \
  'https://<KEFU_HOST>/client/chatMessage/tourists/getAppId?appName=<品牌名>'
```
正常回显：`HTTP/1.1 200` `{"code":0,"msg":"成功","data":"<appId>","success":true}`

## 第 2 步：主判据 —— 枚举该租户全部坐席
```bash
curl -sk --noproxy '*' -H 'User-Agent: <UA>' \
  'https://<KEFU_HOST>/client/chatMessage/tourists/getAgents?appName=<appId 或品牌名>'
```
判据（200 + 业务数据即成立）：
- `code:0` / `success:true` / `data` 为数组，元素含 `name`（坐席真实姓名/昵称）、`id`（32 位 hex 内部 agentId）、`headImg`（对象存储直链，常见阿里云 OSS `*.oss-accelerate.aliyuncs.com` / `*.oss-cn-*.aliyuncs.com`）、`status`、`busy`。
- 该列表即内部人员身份信息，同时 `id` 可作为后续身份猜测键（喂给 `getPage?userId=`）。

## 第 3 步：会话读取（横向价值有限，仅作佐证）
```bash
curl -sk --noproxy '*' \
  'https://<KEFU_HOST>/client/chatMessage/tourists/getPage?userId=<任意非空>&pageNum=1&pageSize=100'
```
仅校验 `userId` 非空；但游客 uid 是「毫秒时间戳+UUID」高熵，数字空间稀疏，遍历产出很低。

## 阴性对照（必做，排除「统一兜底页假 200」）
| 请求 | 期望回显 | 含义 |
|---|---|---|
| `getAgents`（不带 appName） | `{"code":-1,"msg":"appName can not be null"}` | 有参数校验，非兜底页 |
| `getAgents?appName=KDpay` / `=hd` | `{"code":-1,"msg":"appName error"}` | 租户键按实例隔离，不通用 |
| `getPage?userId=1` | `200` 但 `totalElements=0` | 名单为独立可读数据，非缓存伪造 |

## 常见失败原因
1. **appName 用错**：不同实例的品牌值不通用（如 `cbpay` / `KDpay` / `hd` 互斥），先无参探一次拿到 `appName can not be null` 确认接口在，再逐个试品牌名。
2. **路径前缀错**：本族有 `/client/chatMessage/tourists/**` 与 `/customer_api/client/chatMessage/tourists/**` 两种构建；后者（HDPay 系）不带 `/customer_api` 会 404/302。
3. **拿到 HTML/挑战页**：本机代理未禁用，或目标 WAF 拦截 UA；换 `--noproxy '*'` + 常规 UA 重试。
4. **同部署多入口数据不一致**：同一套后端的 1./2./3. 号入口坐席人数可能不同（实测 4 vs 5 vs 6），不要因计数不符判为假阳性。
5. **想去坐席后台**：`/client/chatMessage/agent/**` 一律 302 → `/tokens/error`，加 `Authorization` / `token` / Cookie / query token 均无效（服务端会话态），不要在这里硬碰；改从 `getSocketUrl` 指向的兄弟域找登录入口。