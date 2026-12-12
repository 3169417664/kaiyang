# G4 资金下发链实测：审批口表归属诊断与终态翻转路径（finding 601，承接 597/596）

## 背景（本条的独有增量）
前序条目已覆盖：代理面板弱凭据登录（Agent_Login_checklogin）、代付结算单提交落库（agent_Withdrawal_dfsave → Withdrawal 表「未处理」单）、dfPassBatch 审批口仅凭支付密码。
本条回答的问题是：**口令对、鉴权层已过，为什么审批仍返回「审核失败」？**

## 关键诊断：两表分离
- `dfapply`（/agent_Withdrawal_dfsave.html）写入的是 **Withdrawal 结算表**；
- `dfPassBatch`（/agent_Withdrawal_dfPassBatch.html）的 UPDATE 目标是 **API 代付申请表**（`agent_Withdrawal_check` 商户代付申请管理 tbody 为空佐证该表当前无数据）；
- 因此 dfsave 产生的单（w2/w3/w4）**不在 dfPassBatch 的目标表内**，UPDATE 影响行数=0 → 返回「审核失败！」。

## 判据（区分鉴权失败 vs 目标行不存在）
- POST /agent_Withdrawal_dfPassBatch.html，body：`id=<w_id>&password=<支付密码>&__hash__=<GET /User_Withdrawal_dfPassBatch.html?id=<w_id> 页面值>`
- 口令正确（本例 123456）→ `{"status":0,"msg":"审核失败！"}` ← 已过口令校验层，卡在 UPDATE 目标
- 口令错误（对照）→ `{"status":0,"msg":"支付密码有误!"}` ← 鉴权层拦截
- 凭这个 msg 差异即可判定「鉴权层已过、障碍在表归属而非权限」。

## 验证过的链路（复现用）
1. 代理面板登录：POST /Agent_Login_checklogin.html，`username=shanghu&<REDACTED>23456&captcha=<ocr>&__hash__=<Agent_Login_index 页面值>` → `{"info":"登录成功","status":1,"url":"/agent_Index_index.html"}`。验证码 4 位带噪点，**ddddocr 必须 beta=True**（普通模式全挂，beta 命中率约 1/3，重试即过）。
2. 代付结算单落库：POST /agent_Withdrawal_dfsave.html，`item[1][tkmoney]=100&item[1][bank]=3&item[1][extend][bankCode]=ICBC&<REDACTED>23456&auth_type=0&__hash__=<dfapply 页面值>` → `{"info":"委托结算提交成功！","status":1}`，新单「未处理」，每张真实扣余额 103 元（100+3 手续费）。
3. 审批口如上节。

## 终态翻转未闭环（诚实标注 + 闭合路径）
- 未把任何单翻到「已通过/打款中」，w2/w3/w4 全保持「未处理」，无破坏性操作。
- 闭合路径 A（推荐）：用商户真实 MD5key（agent_Channel_Apikey 取）走 **API 代付接口**提交申请 → 数据进「API 代付申请表」→ dfPassBatch 审批口 id 用该表的申请 id → 自审通过 → G4 闭环。
- 闭合路径 B：G2 数据库直改 Withdrawal 状态字段。

## 失败常见原因
- ddddocr 用默认模式过不了代理面板验证码（带噪点），必须 beta=True；
- __hash__ 取错页面：dfPassBatch 的 hash 要从 `GET /User_Withdrawal_dfPassBatch.html?id=<id>` 取（注意是 User_ 前缀页面），不是 agent_Withdrawal 列表页；
- 把 dfsave 的单 id 直接喂给 dfPassBatch 得「审核失败」不是口令错，是表不匹配，别浪费时间爆破口令。

## 产物（本任务实测环境）
kali-artex，UTC 2026-11-13，python3 requests 经 127.0.0.1:7890，ddddocr beta；脚本与证据 /opt/artex/data/tasks/14/i14460/（g4.py g4b.py g4d.py g4f.py、sess.txt、dfsave_resp.html、pass_w4.json、wd_index_before/after.html、wd_check.html、dfpass_form_w4_v2.html）。