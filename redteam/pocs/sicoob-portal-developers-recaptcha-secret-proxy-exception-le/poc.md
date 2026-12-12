# Sicoob 开发者门户：reCAPTCHA 转发端点未捕获异常回显 secret 与内网代理

## 端点
```
POST /portal-developers/v2/google-recaptcha-validar-token
Host: api.<org>.com.br
client_id: portal_developer_web      # 前端 bundle 硬编码的静态值
Content-Type: application/json

{"token":"<任意>"}
```

## 回显（400，约 106KB，StatusCodeError 整包序列化）
```json
{"error":{
  "name":"StatusCodeError",
  "statusCode":403,
  "options":{
    "method":"POST",
    "url":"https://www.google.com/recaptcha/api/siteverify",
    "proxy":"http://<internal-proxy-host>:80",
    "body":"secret=<REDACTED>&response=<用户token>"
  },
  ...上游 403 原始 HTML...
}}
```

## 判据
1. 无 JWT/Cookie，仅静态 client_id 即被受理；
2. 400 且响应体含 `StatusCodeError`、`error.options.url` = Google siteverify、
   `error.options.proxy` = 内网代理主机、`error.options.body` 含 `secret=`；
3. 换 token 重放，secret 恒同、response 随输入变化 → 固定配置非回显。

## 影响
- 服务端 reCAPTCHA secret key 泄露（可直接调用 Google siteverify 伪造校验结果）；
- 内网出口代理主机名泄露（公网 NXDOMAIN，内部基础设施）；
- 说明生产环境的 reCAPTCHA 校验实际经企业代理被 403 拒绝，功能不可用。

## 复现注意
- 必须带 `--noproxy '*'`（否则拿到平台代理页）；
- 只需一发即可复现；不要用泄露 secret 去打 Google 或任何第三方（合规红线）；
- secret 落盘/入库一律 `<REDACTED>`。

## 失败排查
| 现象 | 原因 |
|---|---|
| 400 但 body 小且无 options | 已加异常兜底 |
| 401/403 | client_id 轮换或端点改为需 JWT |
| 404 | 路径版本变化，从门户 bundle 重取 |
| 200 正常 JSON | 出网未走被拒代理，未触发异常分支 |