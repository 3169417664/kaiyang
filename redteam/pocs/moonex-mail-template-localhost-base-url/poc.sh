# 邮件里的链接 base URL 写成 http://localhost:3000

## 现象
触发「忘记口令」与「邮箱验证」两封事务邮件，邮件正文（text 与 html 两个字段）
里的按钮链接都是：

```
http://localhost:3000/reset-password?token=<TOKEN>
http://localhost:3000/verify-email?token=<TOKEN>
```

而不是生产域名。

## 复现
1. 用一次性邮箱（mail.tm / Mailinator）注册账号，或点「忘记口令」；
2. 取邮件**原始 JSON**（mail.tm `GET /messages/{id}`，Mailinator 走 API），
   而不是渲染后的预览 —— 预览里链接可能被客户端补全；
3. 检查 `text` 与 `html` 两个字段中的 `http(s)://` 前缀。

```bash
curl -sS --noproxy '*' -H "Authorization: Bearer $MAILTM_TOKEN" \
  "https://api.mail.tm/messages/$MSG_ID" | jq -r '.text, .html' | grep -oE 'https?://[^"< ]+'
```

## 判据
- 链接 host 为 `localhost`/`127.0.0.1`/`0.0.0.0` 或内网地址；
- 同批次其他邮件（如订单通知）用生产域名 ⇒ 说明只有这套模板的
  `APP_URL`/`FRONTEND_BASE_URL` 配置错了。

## 影响与利用面
- 用户点开必然打不开 → 口令重置/邮箱验证流程**功能性中断**（业务损失）；
- 若攻击者能在受害者机器上监听 3000 端口，可劫持 token（需社工，实际风险低）；
- 泄露「前端是 Next.js/CRA 跑在 3000 端口」的部署拓扑，利于后续针对性探测；
- 直接证明该环境变量在生产未覆盖，**同一份配置里其他 URL 也可能错**，
  值得继续找回调/支付回跳地址是否也指向内网。

## 失败常见原因
- 邮件客户端把相对路径补成生产域名 → 一定看原始 API JSON；
- 模板做了 host 替换但仅 html 生效 → 两个字段都要看；
- 触发频率限制（1 封/60s）→ 换个一次性邮箱。