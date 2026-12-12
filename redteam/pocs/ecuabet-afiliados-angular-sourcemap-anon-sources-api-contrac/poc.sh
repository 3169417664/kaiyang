# Afiliados 联盟后台 Angular sourcemap 匿名泄露（ecuabet 资产）

## 现象
`https://afiliados.ecuabet.com/` 首页引用：
```
runtime.js / polyfills.js / styles.js / scripts.js / vendor.js / main.js?v=10132
```
`/main.js?v=10132`（200，698481B，application/javascript）文末为：
```js
//# sourceMappingURL=main.js.map
```
`/main.js.map` 匿名 200，436490B：
```json
{"version":3,"sources":["./src/app/register/register.component.ts","./src/app/config/config_ecuabet.js", ... ],
 "sourcesContent":["...完整 TypeScript 明文..."]}
```
同目录另有：
- `/vendor.js.map` → 200，3455837B（219 个 node_modules 源文件 + sourcesContent）
- `/scripts.js.map` → 200，1481638B

共解出 25 个 `./src/app/...` 源文件。

## 请求（最小复现）
```http
GET /main.js.map HTTP/2
Host: afiliados.ecuabet.com
Referer: https://afiliados.ecuabet.com/
Accept-Language: es-ES,es;q=0.9
```
不带 Referer 时 Cloudflare 返回 403（error code: 1009）；补上后 200。

## 从源码还原的 API 契约
`./src/app/services/api-rest.service.ts`：
```ts
api: string = "https://affiliatesapi.virtualsoft.tech";
```
调用方法含 Login / register / forgotpassword / resetpassword / verifyCodeReset / GetRegions，
鉴权为自定义请求头（`swarm-session` 一类），参数与路径在 sourcesContent 里全明文。

## 解析脚本
```bash
python3 - <<'EOF'
import json
m = json.load(open('main.js.map'))
print(len(m['sources']))
for p, c in zip(m['sources'], m.get('sourcesContent') or []):
    print('='*20, p)
    print(c or '')
EOF
```

## 判据 / 失败原因
- 200 + `{"version":3` + 有 `sourcesContent` → 成立。
- 404：构建关掉了 sourcemap，或版本号变了（重取首页）。
- 200 但返回 index.html：SPA fallback，map 不存在。
- 403 / error 1009：WAF 浏览器签名校验，补 Referer + UA + `--compressed`。