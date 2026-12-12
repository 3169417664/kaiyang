# 家族换皮彩票站：前端 bundle 未鉴权 → 全量 /tools/_ajax Action 契约 + 签名算法泄露

## 适用 / 前置条件
- 目标为 系（或其换皮站）的彩票/游戏资金平台，注册页形如 `/register?key=<数字>`。
- 前端为 Vue3 + Vite 构建（`<script src=/assets/index-<hash>.js>`）。
- 通常存在两个端口：注册/展示口（本类为 :7822 收到 307 跳转）与 API 网关口（本类为 :8760），最终 200 落在网关口。
- 无任何账号即可访问（公开静态资源）。

## 步骤 1：旧主域找换皮站群表（溯源链）
换皮盘的旧主域往往还挂着，HTML 里直接内联新站群列表：
```
curl -sk -A "$UA" https://target108.example.com/ | grep -oE 'const pcDomains=\[[^]]*\]|suffix="[^"]*"'
```
判据：出现 `pcDomains=["https://<a>.xyz","https://<b>.xyz",...]` 与 `suffix="/register?key=<数字>"` ⇒ 拿到现运营的全部换皮域名与注册 key。旧主域本身可用作同族资产扩散起点（顺带用证书/构建哈希在 FOFA 枚举同构建舰队）。

## 步骤 2：确认目标是真实运营 SPA（不是空壳）
```
curl -sk -L -A "$UA" -D - https://<域名>/register?key=<key>
```
判据：307 →（跨端口）→ 200，body 几 KB，Vue SPA，含 `/assets/index-<hash>.js`。

## 步骤 3：无鉴权下载 bundle 并提取契约（核心）
首页 HTML 里的 `/assets/index-*.js` 只是入口；真实 API 与签名在懒加载 chunk（services / vendor 等）里：
```
# 从入口 JS 里捞全部 chunk 名
curl -sk -A "$UA" https://<域名>:<port>/assets/index-<hash>.js | grep -oE 'assets/[A-Za-z0-9_.-]+\.js' | sort -u
# 逐个下载（重点 services-*.js / vendor-*.js）
curl -sk -A "$UA" -o services.js https://<域名>:<port>/assets/services-<hash>.js
```
判据（本类实测）：
- `services-*.js` 200 / ~431 KB、`vendor-*.js` 200 / ~194 KB，均无 Cookie/token。
- 在 services.js 里 grep 出 Action 清单：`Action:"login"`、`save`、`guestRegister`、`getUserBanlance`、`getThirdPayInfo`、`member/setBankcard`、`setUSDT`、`setAlipay`、`isGetBindUrl`、`yuebaoToBankApply` …… 共 79 个。
- 签名函数特征：`_i(e,t,a){return ve(e+t+wi(a))}`（即 `md5(host+path+key')` 形态），以及三 header（形如 `Ai.s`）的拼装逻辑。
- 硬编码运营方凭据：`Li="bot<id>:AAF..."`（Telegram Bot Token）、`Di="-<chatid>"`。可直接作为运营方身份线索 / 后续社工与 Bot API 侧信息。

## 步骤 4：验证网关存在且强制签名（判据）
```
curl -sk -A "$UA" -H 'Content-Type: application/json' \
 -X POST https://<域名>:8760/tools/_ajax/getUserBanlance -d '{}'
```
- 回 `200 {"code":"error","data":null,"msg":"服务器内部错误"}` ⇒ 网关存在、Action 被识别、但缺 `encryKey/encryValue` 签名被拒（预期行为，不算漏洞本身，只证明契约已暴露）。
- 若回 404/无该 Action ⇒ 端口不对或非该系列，换 :7822/:8760 重试。

## 后续（本类突破方向）
1. 按 bundle 里的 `_i` 复算签名：`md5(host+path+key')`，key' 由 `wi(a)` 派生（需从 chunk 逆向 `wi` 与三 header 字段名）。
2. 用合法签名打 `guestRegister` / `login` 建号，再依次审计 `getUserBanlance`、`getThirdPayInfo`、`isGetBindUrl` 等资金面接口。
3. 到提现绑卡类接口（`member/setBankcard`、`setUSDT`、`setAlipay`、`yuebaoToBankApply`）验证越权/篡改。
4. 同族扩散：`pcDomains` 列出的兄弟站 + 证书/构建哈希枚举，验证签名算法是否全族通用。

## 失败常见原因
- 只下了 index.js：入口只有路由，Action 与签名在懒加载 chunk 里，必须抓 `services-*`/`vendor-*`。
- 打错端口：注册口与 API 口不同，API 走网关口（本类 :8760）。
- 默认 UA/代理被拦或回 SPA 外壳：固定浏览器 UA，DNS 被 fake-ip 劫持时加 `--noproxy '*'` 并按需 `--resolve`。
- 拿回 `服务器内部错误` 就以为端点无效：它正是"网关在、签名校验在"的证据，继续做签名复算而不是放弃。

## 同类判据小结
- 该类别（换皮盘运营面完整回显）本身是 medium 级信息泄露，价值在于"公钥式"的契约+算法全暴露，可作为签名复算→注册→资金面审计链的突破口。
