## 探测清单与结果（Host: 9299967204-xy8.mm555.co @ 216.250.97.6）

| 路由 | 结果 |
|---|---|
| GET /Member/Login | 200 / 7024B <title>用户登录</title> |
| GET /Mobile/Member/Register | 404 / 0B |
| GET /Member/ForgetPassword | 404 / 0B |
| GET /Member/Register | 404 / 0B（历史 i3355up on xy8；本轮 000 抖动） |
| GET /Member/Forget, /Member/ForgetPwd, /Member/AjaxResetPassword | 404 / 0B（历史 i3191 on xy8） |
| GET /Free/ForgetMFA, /Free/ResetMFA, /Free/ForgetPassword, /Free/GetMFA, /Free/CheckMFA, /Free/SendMFA | 404 / 0B（历史 i3468/t10 on xy8） |
| GET /Member/ChangePassword | 302 Location: /?ReturnUrl=/Member/ChangePassword（会话门） |
| GET /Member/MFASetting | 302 Location: /?ReturnUrl=/Member/MFASetting（会话门） |
| GET /Member/Agreement | 200 / 4433B 只读协议文本（“客户一经在本公司开户”） |

离线：登录页唯一 form 无 action，字段 account/password/code/mfacode；唯一 AJAX = /Member/AjaxLogin 与 /Mobile/Member/AjaxLogin；引用 /Free/VCode、jquery-1.10.2、default/css/login.css、default/js/login_ad.js（仅广告）；链接仅 PC/移动互切与 http://166.tt。

兄弟 vhost yyl3（8936097313-yyl3 / 216.250.96.42）13 条注册/找回命名全部 404/0B（finding 566）。

结论：自助身份获取面不存在，只能靠 口令+MFA（mp555 锁定 / bb353 种子未知）或管理端开号/管理口令。