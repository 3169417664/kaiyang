## 结论
www.hazewang.cn 与 admin.hazewang.cn 的 /api/v1/admin/* 鉴权为「路由匹配后的 per-route dependency」，且两宿主鉴权实现同源。三条高危路由（商户凭据面 / 人工加款 / 卡数据查询）在 www 上同样是路由级 401 门，无鉴权缺口。

## 三态基线（www.hazewang.cn，零凭据）
| 请求 | 状态 | 长度 | sha256(前16) | body |
|---|---|---|---|---|
| GET /api/v1/admin/ailink/status | 401 | 37 | f55fefca3758903e | {"detail":"管理员登录已过期"} |
| GET /api/v1/admin/zzz207nope（自造不存在） | 404 | 22 | 37ec4665a8102d11 | {"detail":"Not Found"} |
| GET /api/v1/admin/{任一挂载路由}（方法不符） | 405 | 31 | 83c09ba9a8daedb1 | {"detail":"Method Not Allowed"} + allow: POST |

## 本轮 8 发实测
1. GET /api/v1/admin/hazepay/account → 405 / allow: POST
2. GET /api/v1/admin/affiliate/manual-credits → 405 / allow: POST
3. GET /api/v1/admin/ailink/operations/cards-query-open → 405 / allow: POST
4. POST /api/v1/admin/hazepay/account  {} → 401 / 37B / f55fefca…f66a0
5. POST /api/v1/admin/affiliate/manual-credits {} → 401 / 37B / 同哈希
6. POST /api/v1/admin/ailink/operations/cards-query-open {} → 401 / 37B / 同哈希

零 422 ⇒ body/pydantic 校验未先于鉴权；鉴权在 router/依赖层。值得注意的是 hazepay/account 的真实前端请求体本来就是 `{}`（「刷新点数」按钮），所以 401 不是畸形 body 造成的假阴性。

## 跨宿主证据强度（重要）
401 的 37B `{"detail":"管理员登录已过期"}` sha256 f55fefca…f66a0 在 www 与 admin 两宿主逐字节相同，且这是**自定义业务文案而非 FastAPI 框架默认模板**（框架默认 404 是 22B 的 `{"detail":"Not Found"}`）。因此它满足「非框架默认信号」标准：www 与 admin 在 admin 命名空间上鉴权口径一致，同族跨宿主结论可以合并，不必再逐条复测。

反面：22B 404 同哈希**不足以**证明同实例（同框架默认模板必然同哈希），任何「测过 A 即覆盖 B」的推断都必须在 B 上实发 1 发复核——本条目就是该复核的产物。

## 证伪条件
① 任一 /api/v1/admin/* 路由零凭据返回 200 或业务 JSON；
② 出现 422（说明 body 校验先于鉴权，handler 跑在鉴权外）；
③ 两宿主 401 文案/哈希出现分化（说明是两套鉴权实现，需各自重测）。

## 复用命令
```bash
H=https://www.hazewang.cn
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
# 三态基线
curl -sk --noproxy '*' --http1.1 -A "$UA" -H "Origin: $H" -D - -o /tmp/b1 "$H/api/v1/admin/ailink/status"
curl -sk --noproxy '*' --http1.1 -A "$UA" -H "Origin: $H" -D - -o /tmp/b2 "$H/api/v1/admin/zzz207nope"
sha256sum /tmp/b1 /tmp/b2
# 目标路由：先 GET 取 Allow，再按 Allow 发 {}
curl -sk --noproxy '*' --http1.1 -A "$UA" -H "Origin: $H" -D - -o /tmp/t "$H/api/v1/admin/hazepay/account"
curl -sk --noproxy '*' --http1.1 -A "$UA" -H "Origin: $H" -H 'Content-Type: application/json' --data-binary '{}' -D - -o /tmp/t2 "$H/api/v1/admin/hazepay/account"
```

## 边界
仅 GET 与空对象 `{}`，未构造任何合法写 body，未加款、未开卡、未改状态；全程零 Cookie/零 Authorization；未重测 admin.hazewang.cn。