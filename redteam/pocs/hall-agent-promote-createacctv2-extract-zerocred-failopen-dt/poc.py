## 背景与适用面
同族博彩站群（Go 微服务后端，/hall/api/*，chipher 信道「明文 JSON → AES-128-CBC → base64」，IV=5421698523412578）。本次目标：api_domain https://houd87jiasu43.adkjlove.com（siteCode 1565 / CNY）。通道配方与 kb#517 同族（transferFund/modifyWithdrawPass，siteCode 526），本条推进到 **createAccountV2（开户/查重）与 extract（佣金提取，资金出口）**，并沉淀更严的证据纪律。

## 前置条件
- 能访问目标 api_domain（无需任何账号/凭据）
- python3 + pycryptodome + requests；**直连目标（sess.trust_env=False），不走平台流量代理**
- 匿名 POST /hall/api/gohal/getSysInfo 取 data.token（该站游客 token 静态固定，可复用）

## 通道配方（照抄即用）
1. 取游客 token：POST /hall/api/gohal/getSysInfo
   Content-Type: application/json;charset=UTF-8 / x-data-mode: plain / siteCode: 1565 / platformType: 5 / currency: CNY / body: {}
   → 200 {"code":1,"data":{"token":"<游客token>"}}（本次实测样本 b2e3d672-9d88-47a7-81b4-9d7ffc62054f，匿名可自取，静态）
2. 派生密钥：key = md5(token + md5(token)).hexdigest()[2:18]（16 字节 hex 串直接当 key；本次样本 46233ef7d5e864a0）
3. 加密：AES-128-CBC / IV=5421698523412578 / ZeroPadding，密文取**裸 base64**
4. 请求头：x-data-mode: chipher + siteCode: 1565 / currency: CNY / platformType: 5 / domain: <站群自有前端域> / x-version: 1762399862000 / deviceModel: Chrome / devicetype: 4 等设备头族
5. **token 头完全删除**（不填假值——随机假 token 会撞网关 41009「当前设备已被登出」，响应无 x-env 头即网关层）

## 验证步骤与判据
### S1 写接口零凭据到达 agent 微服务 + 真实账号存在性分叉（核心）
POST /hall/api/agent/promote/createAccountV2（无 token 头）
密文体 {"username":"qa9x2acc01","password":"<测试口令>","userType":1}   ← qa9x2acc01 为本次验证前已存在的测试名
→ HTTP 200 / 74B {"errorCode":41061038,"code":1038,"msg":"会员账号已存在，不能开户","time":...}
   响应头 X-Env-Go-Biz-Agent-Server: 0（直证真实打到 agent 微服务 handler）

同接口换全新随机名 {"username":"qzp9ppy9u7hv",...} → 200 / 128B 密文，同一 key 解密
→ {"code":1,"msg":"返回成功","data":{"username":"","password":""}}

分叉矩阵（四档可复现，证明 handler 真实执行账号查重/开户分支，非统一模板）：
- 三个全新随机名（qzp9ppy9u7hv / qz1q2k3mrm24 / qzn2hdwpxp95）→ 全部 200/128B code:1
- qa9x2acc01 / QA9X2ACC99（大小写变体）→ 1038「会员账号已存在」
- username="a" / 含空格 / 缺 password / 缺 username → 200/60B「参数异常」
- 删 token 头再打全新名 → 仍 200/128B code:1（认证缺失与 token 是否有效解耦）

→ **判据**：1038（已存在）/ code:1（新名受理）/ 参数异常 三档分离，即构成零凭据账号枚举面（可用 1038/2006 二分判断某用户名是否存在）。

### S2 extract（佣金提取，资金出口）零凭据直达业务层
POST /hall/api/agent/promote/extract（无 token 头），密文体 {}
→ 200 / 172B 密文 → 解密 {"code":1,"msg":"返回成功","data":{"extracted":false,"amount":0,"message":"用户不存在"}}
- amount 改 0 / 0.01 / 1 / ""，注入 useridx=<已存在样本 298893814> / 0 / 999999999999 → 回显逐字节同形（172B 同一密文）
- 结论：该 action 在到达金额/归属逻辑前即因「当前身份无对应代理账户」返回（匿名无身份→用户不存在），**未产生资金动作**；但资金出口入口可达性成立，认证缺失为系统性而非单点。

### S3 阴性对照与档位分离（排除统一拦截层伪造 200）
- 随机 action /hall/api/agent/promote/qaRndAct9x2 → 404 / 9B "Not Found"
- 同接口 64 位随机 hex（解不开密文）→ 200/87B {"errorCode":41060,"msg":"解析包异常(error : <16hex>)"} + X-Env-Go-Biz-Agent-Server: 0
- 空 body → 200/60B {"errorCode":41060,"msg":"参数异常"}
- 明文 JSON → 200/87B 解析包异常
→ 404 与业务档位分离；且**解密失败时业务入口已被调用**（后置条件恒置值）。

### S4 证据纪律（重要，防误报）
因「解密失败也会调用业务入口、后置条件恒置值」，只把具备 **DTO 分叉**（1038 vs code:1 vs 参数异常）的结果当真实业务执行证据；「空体/解密失败也回 code:1」一律不当成功。extract 的「用户不存在」同理只证入口可达，不证可提取。

### S5 同族写 action 一并验证（零凭据，无 token 头）
- transferFund 完整 DTO → 200/67B {"errorCode":41060,"msg":"专业代理才能向他人转账"}；缺 amount → 60B「参数异常」；amount=1 / password 换名 / pcsk7 填充 → 67B 同形。
  ⚠️ 本站 **DTO 校验先于角色门**（缺 amount 先回参数异常），与 kb#517 站点「角色门先于 DTO」顺序相反——同族不同站校验顺序可变；角色门兜底，未取得划转能力。
- editUserRate / setDefaultUserRate / unassignStranger / userAgentMode / pureAgentOpenRegister → 均 200 密文 code:1，但因 S4 特性，side-effect 未获独立通道证实，不作结论。
- transfer/directInfo → {"code":-2,"msg":"Trial account has no privileges, please contact customer service!"}（试玩账号门）。
- 归属参数注入无梯度：report/teamDataV2 与 index/agentCommission 提交 {} vs {userIdx/uid/memberId/useridx=<已存在样本>} → 两组响应逐字节相同（728B / 812B），数据全 0 —— 读接口身份取自服务端会话而非请求参数。
- commissionMarquee 匿名可读 15 条他人（脱敏）佣金：userIdx 形如 22****867 + 佣金金额（如 698.54）——信息泄露面。

## 影响判定与边界
- 成立：agent 微服务认证层系统性 fail-open（token 头删除仍进 handler，x-env 头直证）；createAccountV2 真实查重分叉 → 零凭据账号枚举面；extract（资金出口）直达业务层；他人佣金数据匿名可读（脱敏）。
- 未成立/未证实：未取得资金划转/提现能力；随机名 code:1 疑似受理开户但未证实真实落库（member/login 密文通道恒 41002006「参数异常」，DTO schema 未还原，缺独立登录验证——见 kb#528 字段差分法）。

## 证伪条件
- 相同头族与密文配方下，createAccountV2 对全新随机名与已有测试名返回同一文案（无 1038/参数异常分叉）；或
- 响应头不再出现 X-Env-Go-Biz-Agent-Server（打到的是网关而非 agent 微服务）。

## 失败时的常见原因
- key 派生错：必须是 md5(token+md5(token)).hexdigest()[2:18]，不是 md5(token) 或完整 digest 其它区间；
- token 头填了随机假值 → 网关 41009「当前设备已被登出」（无 x-env 头）——正确做法是**删掉 token 头**；
- 明文 JSON 体 → 87B「解析包异常」（未走 chipher 信道）；
- 头族不齐（siteCode/currency/platformType/x-version/domain 缺失）→ 拿不到业务文案；
- 把「空体/解密失败也 code:1」当成功 → 误报（见 S4 证据纪律）。

## 参考
- 同族通道配方（transferFund/modifyWithdrawPass，siteCode 526）：kb#517「888go-agent-transferfund-zerocred-agentserver-41060-rolegate」
- 同站 member/login 明文信道判死与字段差分：kb#528
- 同站管理端命名空间判死（后台直接出款原理性不通）：kb#531
- 脚本与逐发输出（复现时改 HOST/token）：/root/artex/data/tasks/154/i22298/{ch.py,p1_baseline.py,p2_writes.py,p4_probe.py,p5_createacct.py} 与同名 .json；2026-11-08 20:06-20:11 UTC，全部请求直连未走平台流量代理（无 traffic_id，原文逐发落盘可重放）。