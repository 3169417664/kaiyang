## 识别方法
1. 取 /openapi.json，筛出 security 含 OAuth2PasswordBearer 的 GET 操作。
2. 对同一 URL 做两态对照：
   - 无 Authorization → 401 {"detail":"Not authenticated"}（Www-Authenticate: Bearer）
   - Authorization: Bearer test → 200 + 真实 JSON
3. 变体矩阵：Bearer <空>、bearer x、BEARER x、Bearer null、Bearer 1；再测 Authorization: test / Basic（应为 401）。
4. 排除 WAF 伪造：遍历 path 参数（0/负数/大整数/不存在 ID），应返回独立 404 文案；若所有请求都 200 同体则为边缘伪造。

## 升级检查清单
- 同头打写接口（POST/PUT/DELETE，需先补齐合法 body，否则 FastAPI 先 422 后 401）：若仍 401 "Acceso no autorizado" 说明写处理器单独验签。
- 隐藏路由小字典：/me /self /current /token /refresh /auth/* /debug /env /metrics /database /backup /.git/config /status /version。
- JWT 伪造：alg=none + 常见 HS256 密钥（含 FastAPI 教程默认钥 09d25e09...）。
- 兄弟部署：dev/qa/staging/homo/test 前缀，预发常更宽松。
- 前端 sourcemap 查 checkJWT 实现与硬编码密钥（往往只判 localStorage token 存在）。

## 真实案例（已验证）
https://api-iola.invertironline.com：GET /usuarios/ 无头 401，Bearer test 200 列出 admin(id=1)、gavanses(id=2)；ID 3~12/100 返回独立 404；29 个写操作全部 401；39 条隐藏路由全 404；结论为只读旁路，最大产出 2 个管理员用户名+邮箱。