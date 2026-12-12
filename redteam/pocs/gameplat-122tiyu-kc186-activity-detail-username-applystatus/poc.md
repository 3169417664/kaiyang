# gameplat/122体育 kc186 后端 /api/activity/detail 匿名按 username 读取任意会员活动申请状态

## 结论
`GET /api/activity/detail?activityId=<id>&username=<username>` 是**未授权 + 只读 IDOR**：
服务端完全按 query 参数 `username` 查活动申请记录，与会话身份解绑。任意匿名者只能带
`clientType: WEB` 头即可读取任意会员对指定活动的申请状态。

低危（low）原因：泄露的只是状态位，活动内容本身公开，不涉及余额 / 口令 / 地址。

## 前置条件
- 目标：gameplat/122体育 / CN7 系多租户博彩 SaaS 后端，`/api/` 前缀，Spring Boot，
  域名形如 `kc<license>api.<运营域>`（本例 version=kc186-RELEASE、profile=kc186、license=186）。
- 零凭据：无 Cookie / 无 Authorization / 无签名头。
- 必须带 `clientType: WEB`。
- 需要活动 ID（可匿名从 `/api/activity/list` 获取）与目标会员 username。
- 本机有系统代理时必须 `curl --noproxy '*'`（Python 用 `requests(trust_env=False)`），
  否则代理页 / CF 挑战页会造出假 200。
- 只读 GET，间隔 ≥2s。

## 复现步骤

### 步骤 1：匿名读取指定 username 的 applyStatus
```
GET /api/activity/detail?activityId=65&username=<USERNAME> HTTP/1.1
Host: <kc186api-host>
clientType: WEB
User-Agent: Mozilla/5.0
```
响应（HTTP 200，约 30599B）：
```json
{"code":0,"message":"操作成功","data":{"id":65,"title":"<活动名>","applyStatus":2,...},"succeed":true}
```

### 步骤 2：证明 applyStatus 由 username 参数决定，而非会话
```
# 2a. 不存在的用户名 → applyStatus=0
GET /api/activity/detail?activityId=65&username=zznotexist<随机数>
Host: <kc186api-host>
clientType: WEB

# 2b. 带本人令牌查本人 → 同值（说明会话不覆盖 username）
GET /api/activity/detail?activityId=65&username=<本人>
Host: <kc186api-host>
clientType: WEB
Authorization: Bearer <本人JWT>

# 2c. 匿名查第二个账号 → 也能读到其状态
GET /api/activity/detail?activityId=65&username=<另一账号>
Host: <kc186api-host>
clientType: WEB
```

### 步骤 3（对照）
```
GET /api/activity/detail?activityId=66   # 不存在的活动
→ {"code":400,"message":"该活动不存在"}
```
注意：这是「活动不存在」，不是鉴权拒绝，不要据此判断未授权面已修复。

## applyStatus 语义
| 值 | 含义 |
|----|------|
| 0  | 未申请（也用于 username 不存在 → 存在性 oracle 需谨慎：0 既可能是不存在也可能是未申请） |
| 1  | 申请中 |
| 2  | 申请成功 |
| 3  | 已拒绝 |

## 判据链（必须全过才算成立）
1. 匿名（无 Cookie/Authorization）请求返回 200 + `code=0` + 含 `applyStatus`。
2. 更换 `username` 后 `applyStatus` 随之变化。
3. 带本人令牌查同名 username 与匿名查同值 → 证明参数未被会话覆盖。
4. 用另一账号 username 匿名可读到其状态 → 跨账号只读越权成立。

## 常见失败原因
- 缺 `clientType: WEB` → 空 body 或 400。
- 走了系统代理 → 假 200（代理页 / CF 挑战页），务必 `--noproxy '*'`。
- 请求过快 → Cloudflare 1015/403，放慢到 2–3s。
- 用错 license 世代的域名 → 活动 ID 不属于该租户，返回 400 该活动不存在。
- 只验证「未登录也能查」而不做步骤 2 → 可能只是公开接口，不能下 IDOR 结论。

## 影响
- 任意匿名者可按 username 枚举 / 读取任意会员对某活动的申请状态。
- 可作为账号存在性 / 活跃度画像输入（配合 `/api/activity/list` 先取全部活动 ID）。
- 只读，无写入或资金面影响。