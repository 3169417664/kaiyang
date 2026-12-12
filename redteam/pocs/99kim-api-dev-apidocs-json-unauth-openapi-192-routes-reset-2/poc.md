# NestJS 管理 API /api-docs-json 零鉴权暴露 OpenAPI 全量契约

## 结论

`GET https://<HOST>/api-docs-json` 零 token / 零 Cookie 返回 HTTP 200、
151961 字节 OpenAPI 3.0.0 文档，`info.title="99kim-api"`、`info.version="1.0"`、
`paths` 共 **192** 条。同主机业务端点 `/admin/auth/profile` 无 token 仍 401，
说明这是**独立的未鉴权文档面**，不是 catch-all、不是 WAF 假 200。

## 前置条件

- 目标 443 可达（本目标前置 Cloudflare）
- 无需任何凭据（无 Authorization / 无 Cookie / 无 x-api-key）
- 执行机若配置了系统代理，必须 `--noproxy '*'` 直连；否则代理返回页会污染状态码与体积判据

## 复现命令与判据

```bash
# ① 一发定性
curl -sk --noproxy '*' -o dev_apidocs.json -w '%{http_code} %{size_download}\n' \
  https://dev.99kim.llc/api-docs-json
# → 200 151961

head -c 600 dev_apidocs.json
# → {"openapi":"3.0.0","info":{"title":"99kim-api","version":"1.0"},"paths":{"/":{...},"/api/system-logs":{...}
```

复取两次 md5 一致（本例 `339ce77757b4fff15bd95486bcaf1584`），排除动态噪声。

```bash
# ② 阴性对照：随机路径不是 catch-all
curl -sk --noproxy '*' -o dev_rand.txt -w '%{http_code} %{size_download}\n' \
  https://dev.99kim.llc/zzq9x7rand-doc-4821
# → 404 73
# {"success":false,"message":"Cannot GET /zzq9x7rand-doc-4821","data":null}
```

```bash
# ③ 边界对照：业务端点仍受 Bearer 保护
curl -sk --noproxy '*' -i https://dev.99kim.llc/admin/auth/profile
# → HTTP 401, 54B
# {"success":false,"message":"Unauthorized","data":null}
```

## 离线解析（把契约变成攻击字典）

```python
import json
d = json.load(open('dev_apidocs.json'))
print(d['info']['title'], d['info']['version'], len(d['paths']))   # 99kim-api 1.0 192

# 安全方案：全局 Bearer JWT
print(json.dumps(d['components']['securitySchemes'], ensure_ascii=False))
# {"access-token":{"scheme":"bearer","bearerFormat":"JWT","type":"http","in":"header"}}

for p, ops in d['paths'].items():
    for m, o in ops.items():
        if not isinstance(o, dict):
            continue
        print(m.upper(), p, '|', (o.get('summary') or '')[:90], '|', o.get('security', ''))
```

### 实测命中的关键路由

| 路由 | 方法 | 说明 | security |
|---|---|---|---|
| `/admin/auth/login` | POST | 管理员登录 | 无 |
| `/admin/auth/verify-2fa` | POST | 2FA 校验，`Verify2FADto.secret` = 「Secret base32 khi bật 2FA lần đầu (bước login trả về); bỏ qua nếu đã có 2FA」 | 无 |
| `/admin/auth/validate-token` | GET | 令牌有效性校验 | access-token |
| `/admin/auth/profile` | GET | 管理员资料（无 token→401 已被实测） | access-token |
| `/admin/auth/change-password` | POST | 改密 | access-token |
| `/admin/users/{id}/reset-2fa` | POST | summary「Gỡ secret 2FA (đăng nhập lại sẽ bật 2FA mới)」 | access-token |
| `/api/system-logs` | GET | 系统日志 | access-token |

`/admin/users/{id}/reset-2fa` 是高价值写端点：清掉任意管理员（按 id）的 2FA secret，
该管理员下次登录会重新绑定 2FA —— 有任一有效高权 token 时即为持久化手段；
无 token 时它也是"必须先证明鉴权边界"的写操作清单第一条。

## 常见失败原因

1. **走了系统代理** → 拿到代理页或 9B 5xx：加 `--noproxy '*'`。
2. **路径不对** → NestJS 常见变体：`/api-docs-json`、`/api-docs`、`/api-json`、
   `/swagger/json`、`/docs-json`、`/v3/api-docs`。先扫 6 个候选再判负。
3. **被 CF/WAF 拦** → 403 + Cloudflare 页：换浏览器 UA、`Origin/Referer` 指向主站、串行 1 req/s。
4. **200 但不是 JSON** → 是 SPA 的 index.html 回落，看 `content-type` 与正文首字节。
5. **有 info 无 paths** → 文档禁用了 paths 输出，价值降为版本指纹，转其他面（`/metrics`、`/health`、前端 bundle）。

## 影响面与下一步

- 直接给出管理后台鉴权的**精确字典**：字段名、编码方式、2FA 首绑与已绑两条分支、
  Bearer JWT 方案，弱口令/2FA 绕过/JWT 伪造/BFLA 全部照此发请求，无需猜字段。
- 192 条路径可直接做鉴权面差分：无 token 逐条打，凡返回非 401 即漏挂守卫。
- 此面为只读（GET 文档）即可证实，不需任何写操作。