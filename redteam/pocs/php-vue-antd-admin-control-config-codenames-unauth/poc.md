# vue-antd-admin 风格 PHP 后台 /control 两个读接口未挂鉴权

## 适用对象（指纹）

- 后台前端为 vue-antd-admin 系（Vue + Ant Design），API 统一前缀 `/control/`
- 响应统一 JSON：`{"errCode":<int>,"errMsg":"...","data"|"dataSet":...}`
  - 未登录固定回：`36 字节` 的 `{"errCode":-10,"errMsg":"未登陆"}`（注意是「陆」不是「录」，可作指纹）
- 服务端 nginx + PHP-FPM，响应头 `Content-Type: application/json; charset=utf-8`，
  未登录请求也会下发 `Set-Cookie: PHPSESSID=...`
- 本实例后台入口：`https://<VHOST>/control/index/index`

## 前置条件

- 目标 443 可达，且能直连真实 A 记录 IP（本实例两个 A：202.95.11.240 / 202.95.11.235，
  同一套应用，响应逐字节一致 ⇒ 可任选其一，也可两个都验以确认同源）
- **不需要**账号、Cookie、token、Authorization
- SNI/Host 用真实域名或 IP 字面量均可（实测两者都通）

## 复现请求

### 1) 站点运营配置（核心，478B 量级）

```
GET /control/system/config/get HTTP/1.1
Host: <VHOST>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Accept: */*
Connection: close
```

预期 `HTTP/1.1 200 OK`：

```json
{"errCode":0,"errMsg":"ok","data":{
  "banner1":"/image/6ae450a460a93.png",
  "...":"...",
  "webTitle":"PAD",
  "onlineService":"https://vm.providesupport.com/...",
  "withdrawalCount":"100",
  "withdrawalMoney":"100",
  "caijin":"15000",
  "webNotice":"111111111111"
}}
```

字段含义：`webTitle` 站点标题、`banner1..N` 首页轮播图路径、`onlineService` 在线客服接入地址
（第三方客服平台，可作同运营方横向线索）、`withdrawalCount`/`withdrawalMoney` 提现次数与
金额阈值、`caijin` 彩金数额、`webNotice` 公告。

### 2) 产品字典枚举（433B 量级）

```
GET /control/product/product/codenames HTTP/1.1
Host: <VHOST>
Connection: close
```

预期 `200`：

```json
{"errCode":0,"errMsg":"ok","dataSet":{
  "1_size_1":"Tayang",
  "1_size_0":"Rekomendasi",
  "1_quantity_1":"Standar",
  "...":"..."
}}
```

键名规律：`<产品id>_<字段>_<枚举值>`；本实例语种为印尼语，可据此判断运营地区。

### 3) 负控（必做，决定这条能不能报）

```
GET /control/index/index HTTP/1.1
Host: <VHOST>
Connection: close
```

预期 `200` + **36 字节** `{"errCode":-10,"errMsg":"未登陆"}`。

本实例把 85 条后台 GET 路由全部过了一遍：**只有上述 2 条匿名 200 出业务数据，其余 84 条
全是 36B「未登陆」**。这既证明鉴权中间件确实在工作（排除「整个 /control 都无鉴权」的误判），
也证明这两条是被显式加入了匿名白名单。

### 4) 排除「缓存/默认值」的证伪

每次新建 TLS 连接（服务端都会下发一个新的 `PHPSESSID`），再发 1)、2)：
响应长度与 md5 完全不变，仍是 478B / 433B 的业务 JSON ⇒ 不是会话内缓存或默认空壳。

## 批量普查姿势（同类站群复用）

1. 抓后台 SPA 首页与其主 bundle（`/control/` 下通常有 `index.html` + `/static/js/app.*.js`）。
2. `grep -o '/control/[a-zA-Z0-9_/-]*' bundle | sort -u` 取全量路由。
3. 逐条零凭证 GET，间隔 ≥1.5s，按响应三分类：
   - 业务 JSON（`errCode:0` + data 非空）→ 候选未授权；
   - 36B `{"errCode":-10,"errMsg":"未登陆"}` → 受保护，正常；
   - 404 / HTML → 路由不符。
4. **只读优先**：先跑 `get/list/index/codenames/config` 类；写类接口（`add/update/delete/save`）
   一律用不存在的 id 或空参数验证是否也只回参数错误，禁止真改数据。

## 判据小结

| 现象 | 结论 |
|---|---|
| 200 + `errCode:0` + data 非空，且无任何凭据 | 未授权成立 |
| 200 + 36B `{"errCode":-10,"errMsg":"未登陆"}` | 受保护，判否 |
| 200 但 data 为空数组 / null | 接口放行但无数据，不可定级为泄露 |
| 裸 IP 404 / 但域名 200 | Host/SNI 未钉对，重试 |

## 常见失败原因

1. **裸 IP 直连回 404 或默认站首页**：必须带正确 Host（`--resolve` 或 `-H 'Host:'` + SNI）。
2. **本机有 TUN/代理 → 假响应**：先做负控打 TEST-NET `192.0.2.123:443`（应超时 0B），
   再打目标；或用 raw socket 绑物理网卡（Linux `SO_BINDTODEVICE` / macOS `IP_UNICAST_IF` + bind）。
3. **两个接口回 `errCode:-10`**：该部署已补鉴权，换同运营方其它实例（本族通常多 A 记录/多 vhost）。
4. **只看到 `Set-Cookie` 就以为要登录**：PHP 默认 session_start 会无条件下发 PHPSESSID，
   与鉴权无关，看 body 的 errCode 才是判据。

## 影响与定级

- 泄露：站点运营配置（标题/banner/客服链接/提现阈值/彩金/公告）+ 产品字典枚举值。
- 不含：用户资料、订单、充值提现记录、后台账号、任何密钥。
- 无写入、无越权读取、无放大通道（两个接口均不接受参数，实测加参数响应不变）。
- 定级 **low**（未授权访问 / 信息泄露）。真实价值：确认后台系统族与运营方身份、拿提现阈值与
  彩金参数、`onlineService` 客服平台可作同团伙横向测绘入口。