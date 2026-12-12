# www.v6k.top 伪造客户端 IP 头绕过会话上限 —— 已证否

## 结论
- session.ip 恒等于 TCP 源地址（第三方出口真实 IP），不采信任何客户端 IP 头。
- AUTH_SESSION_LIMIT 的计数维度 = user_id 全局，不是源 IP。
- 因此：换出口 / 伪造 XFF / X-Real-IP / Client-IP / True-Client-IP / 链式 XFF 都不能拿到新会话。
- 唯一可行：等旧会话 access TTL（约 19 分钟）过期释放槽位，低频轮询登录"抢槽"。

## 实测证据（2026-11-12）
| 请求 | 结果 |
|---|---|
| 新号 uid=1317 登录 + XFF: 203.0.113.77 | 200，session.ip="111.192.42.61"（出口真实 IP）|
| 同号登录 + XFF: 198.18.7.9 | 200，session.ip="111.192.62.72" |
| 同号 6 次登录，出口轮换 + XFF 198.51.100.100~107 | 6/6 200，6 个 session.ip 全为出口真实 IP |
| uid=1195 直登（任意出口/任意 XFF）| 409 AUTH_SESSION_LIMIT |
| X-Real-IP / Client-IP / True-Client-IP / 链式 XFF | 409 或隧道失败，均无效 |

## 抢槽脚本
/opt/artex/data/tasks/10/i_xff/grab_slot.py
用法：`python3 grab_slot.py 45 30`（45s 间隔、最多 30 次），命中 200 即把完整 access_token 写入 grabbed_token.txt，并自删多余会话。

## 相关接口
- POST /api/user/login
- GET /api/user/sessions（列自己的会话，200）
- DELETE /api/user/sessions/{sid}（删自己 200 + revoked_sid；删他人 404）

## 别踩的坑
不要看到"第一次 XFF 请求返回 200"就认定绕过成立 —— 那是会话槽位被 TTL 释放的瞬间被撞上，与 XFF 无因果关系。判定必须看响应里的 session.ip 字段。