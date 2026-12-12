# 结论（负面情报，实测坐实）

对 siteCode 2798 的 `POST /hall/api/member/login`（chipher，username+userpass+loginType:1+os_type+clientType+currency:CNY+sitecode:2798，guest 静态 token）做**客户端通道维**系统差分，28 发全部落同一门，无任何变体离开 41001125。

## 逐字节同构组（去掉 time 后完全相同的 JSON 字面，94B）
```
{"errorCode":41001125,"code":1125,"msg":"62c528ead784206de7e6db17765b9ac0"}
```
覆盖变体（每个单变量）：
- os_type = 1 / 2 / 3
- body clientType = 1 / 2 / 5
- header platformtype = 1 / 3 / 4 / 5
- fromClub = 3（**header 与 body 各测过**）
- appsystem = Android / iOS / app（含 source=app、devicemodel=Pixel 7）
- appversion & x-version = v7.6.49 / 8.0.0
- **错误口令 Wr0ngPass9**（与正确口令零分叉）

## 同族对照
- `POST /hall/api/member/agent/login`（username 键）：无 fromClub / 带 fromClub=3 / 基线同体，三发同构
  `{"errorCode":41031125,"code":1125,"msg":"62c528ead784206de7e6db17765b9ac0"}`
  → 与 member/login 同一 captcha_id，只差 errorCode 前缀（4103 vs 4100），门在同一位置。
- **agent/login 只绑 username 键**：用 `account` 键回 41031128「用户名不能为空」（89B）。历史"username/account 双键均可"只对 member/login 成立。

## loginType 值域（新增量）
`loginType = 2 / 3 / 4 / 5 / 6 / 7` 六发全部 → `200/91B {"errorCode":41001128,"code":1128,"msg":"不支持当前登录类型","extra":{"prompt":1}}`
只有 `loginType=1` 被接受。**本租户没有手机号/邮箱/验证码登录等可绕开图形门的旁支。**

## DTO 必需项（新增量）
- 空 `token` 头 → `200/66B {"errorCode":41002006,"code":2006,"msg":"参数异常"}`
- 明文语态（`x-data-mode: plain` + JSON body）→ 同上 66B
→ token 头与 chipher 语态同属封装层必需项，离开任一即掉出业务层。这解释了"完全零 token 打不通"不是门序问题。

## 判据与证伪
- 正确口令与错误口令**零分叉** ⇒ 图形门严格前置于口令比对，且完全不消费口令字段。
- 全部通道变体逐字节同构 ⇒ 图形门与客户端通道无关。
- 全程无锁定、无限频、无 429，响应时间恒 ~0.3s（28 发 3 分钟内完成）⇒ 节流（若有）只在 validate/v4 与真实点选提交侧。

## 复用建议
1) 不要再派"换 os_type/platformtype/appsystem/版本/fromClub 绕图形门"类意图，本维已穷尽。
2) 若后续由真机/真浏览器取到真实 geeToken，可**同时**打 member/login 与 agent/login（同一 captcha_id，可能共用校验中间件），一发判是否签发 token/newjwt。
3) 用户名键差异记住：member/login 认 account 与 username；agent/login 只认 username。

## 脚本
`/root/artex/data/tasks/150/i_loginch/ch.py`（通道全部做成参数，可直接复用）；样本 `b_*.txt` / `h_*.txt` / `all_loginch.json` 同目录。