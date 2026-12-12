## 背景
同族博彩站群（Go 微服务后端，前端入口 xn--888-c33fo81g.bjjdnz.com、api_domain jdgj-9191-casfegsr.datangjiu.net，siteCode 526 / CNY）前后端通信为「明文 JSON → AES-128-CBC → base64」的 chipher 信道。实测该站 agent 命名空间（/hall/api/agent/promote/*）与 member 安全接口（/hall/api/member/user/security/*）在完全删除 token 头的情况下，请求仍能进入微服务 handler（响应头 x-env-go-biz-*-server: 0 证明真实打到业务层），即认证层 fail-open；但以「角色门/二次验证门」兜底，未授予资金能力。

## 关键配方（照抄即用）
- 请求体：AES-128-CBC / ZeroPadding，key = md5(token + md5(token))[2:18]（16 字节 hex），IV = "5421698523412578"，密文 = 裸 base64。token 用任意站点游客 token 值即可——服务端「解密」与「token 校验」解耦（token 头缺失不阻止解密与业务执行）。
- token 头：**完全删除**，或用真游客 token。填随机假 token 会被网关设备校验拦（200 {"code":-1,"err_code":41009,"msg":"当前设备已被登出..."}，无 x-env 头 = 网关层）。
- 头族：x-data-mode: chipher + siteCode/currency/language/platformType:5/x-version/appVersion/device/domain/webauthnDomain/x-custom-referer 等 25 字段设备头（从同族站前端 bundle 抄）。本接口在极简头下也实测可达（89B 41060 + x-env 头），完整头族更稳。
- 判定真打到 agent 微服务：响应头 x-env-go-biz-agent-server 存在。

## 复现（零凭据，无任何账号）
### A. transferFund 划转接口（认证缺失 → 41060 角色门兜底）
POST /hall/api/agent/promote/transferFund
头：删 token 头 + 上述头族；体：密文({"toUseridx":"999999999999","toUsername":"qa7f3c1e9d","amount":0.01,"password":"<自造测试口令>","remarkInternal":"","remarkUser":""})
→ HTTP 200 / 89B {"errorCode":41060,"code":0,"msg":"专业代理才能向他人转账","time":...} + x-env-go-biz-agent-server: 0

DTO 形态零梯度（角色门先于 DTO 校验）：toUseridx 数字型 / 删 remark 两字段 / password 换名 withdrawPassword / 只留 username → 全部 200/89B 逐字节同形（仅 time 变化）；金额改 1 或 100、填自有账户 idx、额外加 role 类字段、空密码/无密码 → 同 89B；删 amount → 68B「参数异常」（仍在角色门内）。

档位分离（排除统一拦截层伪造 200）：
- 随机不存在 action /hall/api/agent/promote/qaRndAct9x2 → 404 / 9B "Not Found"
- 密文解不开 → 200/97B "解析包异常(error : 16hex)"（仍是 41060）
- 空 body → 200/68B "参数异常"（仍是 41060）
→ 404 与业务角色门档位分离，200/89B 是真实业务层角色门。

### B. modifyWithdrawPass 提现密码设置接口（认证缺失 → loginPass 二次验证门兜底）
POST /hall/api/member/user/security/modifyWithdrawPass
密文({"withdraw_pass":"<自造测试口令>","secondVerify":{"type":0}})
→ 200/146B {"errorCode":41031247,"code":1247,"msg":"安全配置有更新，请再次操作","extra":{"verifyMethods":{"loginPass":true}}} + x-env-go-biz-member-center-v2: 0
- type=4（QUESTIONS）分支返回独立文案 41031204「未设置密保」→ type 枚举被真实消费；
- type=3/5 与 1247 同形；
- 空 DTO → 200/89B 41032006「withdrawPass为必填字段」（字段层可达）；
- 该站的二次验证门不可满足：verifyLoginPass 为空实现且不下发 ticket，零凭据/普通会话均无法通过。

## 为什么定性为「认证缺失但被角色门兜底」（纵深残留缺陷）
- 认证层缺失：token 头完全删除，请求仍进入微服务 handler（x-env-* 响应头 + 41060 文案）。
- 未授予资金能力：transferFund 在到达提现密码校验层（4106423「提现密码错误」——已知存在于同微服务其它 action，完整 DTO + amount>0 时实测返回过）之前就被 41060 拦下；modifyWithdrawPass 被 loginPass 二次验证门统一拦死（type=0/3/5 同码 41031247）。
- 真正风险：该站 agent 命名空间逐 action 鉴权漏配是系统性的——一旦任一写 action 的角色门漏配或角色门可被参数翻转，即直达提现密码校验层（4106423），构成直接资金写面。

## 失败时的常见原因
- 请求体没用 chipher 密文（明文 JSON 通常拿不到业务响应/落解析层错误），或头族不齐（siteCode/currency/platformType/x-version 等缺失拿不到业务文案）；
- key 派生错：必须是 md5(token+md5(token))[2:18]，不是 md5(token) 或完整 hexdigest 的其它区间；
- token 头填了随机假值 → 被网关设备校验拦（41009「当前设备已被登出」）；
- 把「密码错误计数」类错误码（4105423/41064025）当角色门——本链路全程不消耗计数（未出现这两个码）。

## 证伪条件
- 若带合法专业代理 token 调 transferFund 仍回 41060，则「角色门语义」判断错；
- 若某 DTO 形态能让零凭据请求越过 41060 到达 4106423，则本缺陷升级为直接资金写面。

## 参考
- 脚本与逐发输出（复现时改 HOST/token 即可）：/root/artex/data/tasks/144/i21530/{p1_window.py,p2_branches.py,p3_fixpath.py,p4_dto.py,verify_432*.py} 与对应 .json；依赖 pycryptodome（AES）。
- 同协议族读面参考知识库条目「WG-lobby 游客 token 数据面导出接口的数据访问验证」（getSysInfo 取 token + chipher 重放 + 响应解密）。