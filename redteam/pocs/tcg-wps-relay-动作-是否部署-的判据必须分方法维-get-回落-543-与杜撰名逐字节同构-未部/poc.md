# /wps relay 动作部署判据：必须分方法维

## 一、踩到的假阴性
两条 MCSFE_ 分红写名（MCSFE_modifyContractDividend / MCSFE_updateContractDividend）用 GET 投递：
- 零凭据 → 401/87B #385 login.not.session
- 带自有会话 → 400/128B #543 function.not.available，x-module-id **空**

如果只看会话态 GET，会得出"未部署"的错误结论——因为 #543 归一化后与杜撰名 MCSFE_zzNoSuchName9q 的响应 sha256 前缀**逐字节相同**（b0510b9cfc76，把 `#NNN-xxxxx` 归一化后）。

同一动作改 POST 空体：
```
400/132B x-error-code=request_param_err  x-module-id: SIGNCONDIV3
{"success":false,"errorCode":"request_param_err","message":"缺少资料或格式错误…(#766-xxxxx)"}
```
→ 越过会话分发层，进入 DTO 绑定。**POST 才是实际装配的方法。**

## 二、判活三态表（同一 URL，只改方法）
| 方法 | 形态 | 响应 | 判读 |
|---|---|---|---|
| GET | 零凭据 | 401/87B #385，xmid 空 | 名字在册（会话闸命中） |
| GET | 带会话 | 400/128B #543，xmid 空 | **方法维未注册**，不是"未部署" |
| POST | 零凭据 | 401/87B #385，xmid 回填 | 名字在册 |
| POST | 带会话 + 空体 | 400/132B #766，xmid 回填 | 活 handler，已到 DTO 绑定 |

判据口诀：
1. **x-module-id 是否回填**比状态码更能指示路由层级——GET 形态不回填是方法维特性，不能当穿透证据。
2. **#543 必须与杜撰名做归一化 sha 对照**；同 sha 只能推出"这一方法维没路由到真动作"。
3. 空体落 #766 = DTO 有必填键；落 #543 = 方法维没注册。

## 三、拿到 #766 之后：别猜字段名，去读前端 bundle
从 ac 控制台 bundle 的调用点原文取真实 DTO（本环境 `/root/artex/data/tasks/135/i2009/ac-control-shanshan.11e92c59.js`）：
```
modify: {downline, rate, betVolume, activeMember, netLoss, productType, computationPeriod, status:"E"}
update: {target,    rate, betVolume, activeMember, netLoss, type:"CONS", status:"E"}
```
实投结果：
- `MCSFE_modifyContractDividend` + downline 形态 → **400/105B #116 contract.param.error「请输入正确签约条件」**（DTO 契约通过，进业务参数校验）
- `MCSFE_modifyContractDividend` + target 形态 → 仍 #766（该 handler 不吃 target，两代 DTO 不通用）
- `MCSFE_updateContractDividend` + target 形态 → **400/133B #1078 invalid_contract_status「当前契约状态已变动，不允许重复异动」**（进业务状态机，且按会话主体解析）

## 四、边界（诚实口径）
到达 #116 / #1078 只证明参数契约与身份解析通了，**不构成漏洞**：本轮同轮余额 `/wps/v2/wallets/balance?typeId=0` 前后均 200/332B、sha 6efa01f0106c 零 delta，无 200 success。

要继续必须补两个数据前提，而不是继续磨 DTO：
- 自有主体是否真有契约对象 → 先读 getContractDividendInfo(PLATDIVINFO3) / getContractHistory(SIGNCONDIV3)
- rate / productType / computationPeriod 的合法档位 → 从 divConfigRatesInfo(PLATDIVINFO3) 或账单费率表取，别自造数值