# ubetasia.com /backend/v1/agent/center：登录态 PLAYER 可读运营方 preview 占位配置（联系方式/万象账号/外围域名）

## 适用面
- 产品形态：使用 `X-LuckOne-Audience` 请求头的 LuckOne 系自研博彩平台 /backend API
- 入口：`GET /backend/v1/agent/center`（Bearer PLAYER token；agentMode=全民代理，注册即代理、无需审核）
- 严重度 low：只泄露运营身份/外围基础设施情报（OSINT 级），不含凭据或可直控密钥

## 前置条件
1. 任意 PLAYER 账号：`POST /backend/auth/register` 零验证即可注册（无验证码/无邮箱核验/无限速），注册即得功能完整账号
2. 注册响应中的 `accessToken`（HS256 Bearer，expiresIn 43200s = 12h）

## 复现步骤
1) 零验证注册拿 token：
```http
POST /backend/auth/register HTTP/2
Host: ubetasia.com
Content-Type: application/json
X-LuckOne-Audience: player

{"email":"final_ready_<ts>@example.com","password":"Fin4lProbe!<ts>","displayName":"FinalProbe","acceptedTerms":true}
```
→ `HTTP/2 201` `{"accessToken":"eyJ...","tokenType":"Bearer","expiresIn":43200}`

2) 带 token 读代理中心：
```http
GET /backend/v1/agent/center HTTP/2
Host: ubetasia.com
Authorization: Bearer <accessToken>
X-LuckOne-Audience: player
```
→ `HTTP/2 200`（3785 B），top keys=[brand,preview,invite,settlement,washLevels,partnershipLevels,me,menus,activeNote,entries,team,finance]
命中点在 `preview` 对象（面向代理的运营配置占位未清理）：
```json
{"note":"PREVIEW ONLY – 上线前替换","email":"k982982@163.com","wanliAccount":"982982","wanliDownload":"wt982.com","promoDomain":"421pwb.982832.com:2083"}
```
curl 等价：
```bash
curl -s -H "Authorization: Bearer <accessToken>" -H 'X-LuckOne-Audience: player' https://ubetasia.com/backend/v1/agent/center
```

3) 阴性对照（证明数据面属登录态可见的运营配置，而非未授权接口）：
```http
GET /backend/v1/agent/center HTTP/2
Host: ubetasia.com
（无 Authorization）
```
→ `HTTP/2 401` `{"message":"missing_token",...}`

## 判据（命中标准）
- `preview.note` 含 "PREVIEW ONLY" 且 `preview.email`/`wanliAccount`/`promoDomain` 为非空真实值 → 泄露成立
- 附加：`me.account`（如 UB115245）与 `team[].account` 暴露完整内部 user id（与 JWT sub 同源，敏感性低）
- 情报价值：运营方真实联系邮箱 / 万象（wanli）账号 / 客户端下载域 / 带 cPanel 端口(:2083)的促销域名 → 站点主体身份关联、外围资产测绘、定向钓鱼素材

## 注意与失败常见原因
- 缺 `X-LuckOne-Audience: player` 头 → 401/403 或返回错误 audience 的数据
- token 过期（12h）或注册 body 缺 `acceptedTerms:true` → 注册/请求失败
- 已修复态：部分部署上线前已清理 preview 占位 → preview 为空对象或缺字段，判不中，勿反复耗包
- 泄露出的外部域名（wt982.com / 421pwb.982832.com）不在本靶授权范围时**仅记录，不发起任何请求**

## 来源
- 首次发现：fact#3375（意图 #3316 前端 chunk 逆向出的接口清单与 preview 字段）
- 复现验证：意图 #3987 用新注册账号重新复现（2026-11-04 本机 curl 直连），finding_id=159（task#25）