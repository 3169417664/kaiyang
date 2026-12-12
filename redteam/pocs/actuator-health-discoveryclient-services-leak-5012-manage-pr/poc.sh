# Spring Boot Actuator /actuator/health 零凭据服务发现名泄露 + 管理前缀登录态墙定位

> 与知识库条目 #523 的区别（先读，避免走错路）
> - #523：rns-gateway 家族，泄露面在 **metrics**（`spring.cloud.gateway.requests` 的 routeUri/routeId tag）；
>   其 `/actuator/health` 只回 49B `{"status":"UP","groups":["liveness","readiness"]}`，**不泄服务名**。
> - 本条：ind 产品线网关，泄露面在 **health 本身**（`discoveryComposite.discoveryClient.details.services`，828B），
>   而 metrics 网关指标端点全是 Spring MVC 404 白包，**没有**网关指标面。
> ⇒ 同一个"Spring Cloud 网关"外衣下至少两种实现，**两个端点都要打**，任一方 404/49B 都不能否定另一方。

## 前置条件
- 目标是 Spring Boot 3 / Spring Cloud 网关（或任意开了 actuator 的 Spring 服务），域名可直连。
- **零凭据**：无需 token / Cookie / 账号，纯只读 GET。
- **必须 `curl --noproxy '*'` 直连**。走本机或平台代理会得到 000 / TLS EOF / 被改写的 body，
  会产生"端点不存在"的假阴性（本环境已复现过该坑）。
- 网关域名来源优先级：前端 bundle 里的 `ApiHost`/`ApiUrl` 常量 > CT 日志反查子域 > 字典。
  不要靠字典猜 gw 子域，命中率低且噪音大。

## 1) 核心一发：health 直读内部服务发现名

```bash
GW=https://<sub>-dev-gw.<root>
curl -sS -D- --noproxy '*' "$GW/actuator/health"
```

实测回显（HTTP/2 200，`content-type: application/vnd.spring-boot.actuator.v3+json`，828B）：

```json
{"status":"UP","components":{"discoveryComposite":{"status":"UP","components":{"discoveryClient":{"status":"UP","details":{"services":["ind-gateway","ind-payment","ind-auth","ind-config","seata-server","ind-job-executor","ind-client","ind-member","ind-game","ind-balance","ind-manage"]}}}},"diskSpace":{...}}}
```

判据：
- body 里出现 `components.discoveryComposite.components.discoveryClient.details.services`
  且是**字符串数组** ⇒ 服务发现注册名全量清单零凭据外泄。
- 只出现 `{"status":"UP","groups":[...]}`（约 49B）⇒ 该实例未开 discovery 指示器/是另一实现，换实例再试。
- 返回 HTML/SPA 首页或 `{"code":404,...}` 包装 ⇒ 走的是静态兜底，不是真 actuator。

价值：一次请求拿到内部角色清单。本例中 `ind-manage`（管理）、`ind-payment`（资金）、
`seata-server`（分布式事务中间件）直接决定后续前缀探测顺序和资金链路的分析面。

## 2) 管理前缀存在性预言机 + 登录态墙指纹

```bash
curl -sS -D- --noproxy '*' "$GW/<svc>-manage/"
curl -sS -D- --noproxy '*' "$GW/<svc>-manage/login"
```

实测两者均 `HTTP/2 200`、`content-type: application/json`、**77B、逐字节相同**：

```json
{"code":5012,"msg":"你的登陆已失效，请重新登陆","success":false}
```

判据：
- 整前缀 **含 `/login` 自身与任意不存在子路径** 统一回同一个业务错误码 ⇒ 该前缀被真实挂载，
  且由业务层统一强制登录态（不是路径级鉴权），即"后台管理入口的真实承载宿主 + 防护形态 + 错误码指纹"。
- **必做阴性对照**：`GET $GW/<未挂载前缀>-zzz-<随机串>` 应回网关静态 404 包装
  （形如 `{"code":404,"msg":"404 NOT_FOUND \"No static resource ...\"","success":false}`）。
  若对照前缀也回同一个 5012，说明该实例是"全前缀强制登录"，宿主结论降级。
- 错误码可作产品线指纹：ind 线 = `5012`「你的登陆已失效，请重新登陆」，
  rns 线 = `5004`「您的登录状态已失效」。据此可区分同操作方不同产品线的网关。

## 3) 三向互证：把"猜到的网关"变成"前端真实调用的网关"

```bash
# a) CT 日志拿子域（每根域 1 次，crt.sh 偶发 502，重试 1 次即可，别刷）
curl -sS --noproxy '*' -A "$UA" -o crt.json 'https://crt.sh/?q=%25.<ROOT>&output=json'
#    common_name + name_value 合并去重，与已登记子域做集合差分

# b) 命中后台前端后，拉主 bundle（只 1 次），本地 grep 不再发请求
curl -sS -D- --noproxy '*' https://<admin-front>/          # 判据：title 含"后台管理系统/管理后台"
curl -sS --noproxy '*' -o main.js https://<admin-front>/static/js/main.<hash>.js   # 本例 2.43MB
grep -oE 'ApiUrl:[^,]{0,80}|ApiHost[^,]{0,80}|https?://[A-Za-z0-9._-]{4,60}' main.js | sort -u
```

本例 bundle 内实测常量：
- `ApiUrl:`${S.开发}ind-manage`` / `${S.测试}ind-manage` / `${S.预发}ind-manage` / `${S.生产}ind-manage`
- S 常量表：开发/测试 = `https://ind-dev-gw.cocokobe.com/`，预发/生产 = `https://gw.<prod-root>/`
- 另有 host 特判分支把 `ApiHost/ApiUrl` 改写为另一个 saas 网关域名（说明同一前端制品跨入口复用）

⇒ 前端 → 网关 → 管理服务链路闭环，网关与 `/<svc>-manage` 前缀都是前端真实调用的，
不是字典撞出来的巧合。同时白拿预发/生产网关域名，供后续平移验证（属另立条目范围）。

## 4) 边界判定（避免把"没开"误判成"不存在"）

```bash
curl -sS -D- --noproxy '*' "$GW/actuator/metrics/spring.cloud.gateway.requests"
curl -sS -D- --noproxy '*' "$GW/actuator/metrics/spring.cloud.gateway.routes.count"
```

本例两条均回 Spring MVC 404 白包 ⇒ **该实例只放开了 health，没有网关指标面**。
- 这不否定第 1 步的结论；也不代表 actuator 没开。
- `/actuator`（自我描述 `_links`）、`/actuator/env`、`/configprops`、`/beans`、
  `/gateway/routes` 本实例未测。若它们回真实数据而非 `{"code":404}` 包装，属更大暴露面，
  **另立条目**，不要混进本条的低危定性。

## 5) 红线与口径

- 只到"入口宿主 + 防护形态 + 错误码指纹"为止：
  不提交任何账号/口令/验证码，不调用任何写接口，不做登录爆破。
- bundle 里若出现 `crypt_key_auth` / `crypt_key` 等密钥常量：仅记录"密钥材料泄露"情报
  （值必须脱敏为 `<REDACTED>` 入库），**不要**用它构造加密请求来"自证"危害，
  那会改变本条的零凭据口径并越出只读边界。
- 未取得管理端任何业务响应时，严重度按 info-leak / low 报，不要把"入口存在"说成"后台可进"。

## 失败常见原因
1. **走代理** → 000 / TLS EOF / body 被改写。必须 `--noproxy '*'`，复核用。
2. health 回 49B 的 liveness/readiness → 这是另一实现（rns 线），不代表本形态不存在；
   把同域池里的网关实例逐个打一遍（health 长度与组件树作同族判据）。
3. 只测 `/ind-manage`（无尾斜杠）或只测 `/login` → 两者都测，尾斜杠有无各试一次，
   并确认 Host 与 bundle 里 `ApiHost` 完全一致（协议、端口、子域一个字符都不能差）。
4. SPA 站点把所有路径兜底 200 + HTML → 必须比对 `content-type` 与 body 结构；
   只有 `application/json` + `code/msg/success` 三字段才是业务响应。
5. dev/qa 环境业务面可能整体冻结 → 但 actuator 面独立运行、照常暴露，别因业务冻结放弃。
6. 实例重启窗口内前缀可能短暂回落明文 404 → 等稳定态复核，别急着判死。

## 升级方向
- 11 条服务名就是前缀清单：按 `/<svc>-payment/**`、`/<svc>-auth/**`、`/<svc>-manage/**`
  逐个做第 2 步的前缀存在性预言机，用错误码/响应体积差异区分"已挂载/未挂载"。
- 确认管理入口宿主后，下一步是管理前端 bundle 的登录参数与加密方式逆向
  （category: frontend-reverse / auth-bypass，另立条目）。
- 若同根域其它网关实例 health 也回 828B 且服务名同构，说明同族部署，
  可横向比对前缀挂载差异，找"某个边缘实例没挂鉴权"的分叉。