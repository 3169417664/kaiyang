# 资金业务网关 /hall/api/** CORS 预检通配（任意 Origin 放行 + 暴露 newjwt/token）

## 前置条件
- 目标是同族白标博彩站群的**同后端 api_domain**（不是主站前端 OSS 主机；打前端域会回 SPA 404/310B 假阴性）。
- 零 Cookie、零 Authorization、零 token；任意 Origin 字符串即可。
- 必须直连：`curl --noproxy '*'`；建议 `--http2` 固定单发（不同协议/边缘节点可能命中不同配置）。

## 复现请求
```bash
curl -k --http2 --noproxy '*' -D - -o /dev/null -X OPTIONS \
  'https://<API_DOMAIN>/hall/api/<任意已挂载路径>' \
  -H 'Origin: https://evil.example' \
  -H 'Access-Control-Request-Method: POST' \
  -H 'Access-Control-Request-Headers: content-type,x-data-mode,sitecode,currency,language,platformtype,token'
```

## 命中判据
```
HTTP/2 200
access-control-allow-origin: *
access-control-allow-credentials: true
access-control-allow-methods: *
access-control-expose-headers: X-Trace-ID, newjwt, token
```
（另可观察 `content-length: 0`；若站点返回 `access-control-allow-headers` 显式含 `token`，一并记录。）

## 为什么是缺陷而不是"本来就公开"
- `access-control-expose-headers` 显式把 `newjwt` / `token` 暴露给脚本读取——这正是该网关登录/换会话成功后回写凭据的两个头名，跨域调用方可直接把新签发的 token 读走。
- `allow-credentials: true` 与 `allow-origin: *` 同时出现属典型危险组合。浏览器在 credentialed 模式下会拒绝 `*`，故**不能**宣称可跨站携 Cookie；但本站鉴权以 token 头为主（token 头整字段删除即回落默认会员档），不依赖 Cookie 也能读取业务数据。
- `allow-methods: *` 使预检对任意方法放行，包括写方法。

## 影响与定级
- 主体增量是"信道隔离失效"而非新的数据泄露：把既有零凭据读面/写面从"需本机直接发包"降到"任意网页访客浏览器内静默触发并读回响应"，亦可构成 CSRF 式写。
- 本轮仅单发预检、未做浏览器内实际跨站读取 ⇒ 定 medium，不升级 high，也不主张已实现跨域获取会话。

## 常见失败原因
- 换另一个 Origin 复测预检不回 `allow-origin: *`（改成白名单/不回 CORS 头）→ 本条不成立。
- 预检回 403 / 无任何 CORS 头 → 不成立。
- 打的是主站前端 OSS 主机而非同后端 api_domain → 310B SPA 404 假阴性。
- 用 HTTP/1.1 或换边缘节点后头族变化 → 固定 `--http2` 并记录响应头指纹。
- 把 `allow-origin:*` + `allow-credentials:true` 直接解释为"可跨站带 Cookie" → 浏览器会拒绝；要按 token 头场景表述。

## 与同族其它条目的关系
- 本条不提供新的读接口，只放大已有 `/hall/api` 零凭据读面与 createAccountV2/backstage 上传等写面；利用时应引用同站已确认条目，不要重复测绘。
- 同族 CORS 参考：kb#955（Origin 反射形态）、kb#530（GoFrame ACAO:*+ACAC:true）。