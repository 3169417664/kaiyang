# 缺 Authorization 头 = 跳过鉴权中间件进入写 handler（DRF 风格 set_* 收款账户）

## 0. 适用指纹
- Django/DRF 风格 JSON API，写接口形如 `/api/v1/user/detail/{id}/<action>/`
- 同一前缀下部分 action 正确回 401（如 `setPayPassword`），另一部分漏挂 → 典型“按 action 逐条挂载”漏配
- 响应体为 `{"code":-1,"msg":"...","data":null}` 信封

## 1. 前置（缺一不可）
- **零账号、零 Cookie、零 Authorization**
- ★ 必须**完全不发送** `Authorization` 头。发无效 Bearer 会被令牌解析器拦成 401，发空 Bearer 也被 401 —— 只有“无头”态才走得到业务层
- 一个已知用户 id 作路径参数（用不存在的超大 id 也能复现同样的 400，说明与 id 是否存在无关）
- 必须 `curl -sk --noproxy '*'` 直连（该站经平台代理稳定 TLS EOF = 假阴性）
- 串行 ≥2.7s/次、无并发；这是写 handler，验证到“回显证明”即可停，不要批量

## 2. 三态分叉（一条命令定生死：同 URL、同 body，只改认证头）

```bash
H='https://<host>'; J='Content-Type: application/json'

# A 完全不发 Authorization —— 期望穿过中间件进入写 handler
curl -sk --noproxy '*' -X POST "$H/api/v1/user/detail/<id>/set_alipay_account/" \
  -H "$J" -d '{"alipay_account":"probe@test.local","alipay_name":"Probe"}' \
  -w '\n%{http_code} %{size_download}\n'
# ⇒ 400 / 116B
# {"code":-1,"msg":"修改失败:AnonymousUser.save() got an unexpected keyword argument 'update_fields'","data":null}

# B 同 URL 加无效 Bearer —— 期望正确 401
curl -sk --noproxy '*' -X POST "$H/api/v1/user/detail/<id>/set_alipay_account/" \
  -H "$J" -H 'Authorization: Bearer invalid-probe-123' -d '...' 
# ⇒ 401 / 79B {"code":-1,"msg":"detail: 此令牌对任何类型的令牌无效","data":null}

# C 同 URL 加空 Bearer —— 另一条 401 分支
... -H 'Authorization: Bearer ' 
# ⇒ 401 / 88B {"code":-1,"msg":"detail: 授权头必须包含两个用空格分隔的值","data":null}
```

## 3. 判据（三条同时成立才算命中）
1. **无头 → 400，且 msg 是框架/ORM 层异常文本**（本例 `AnonymousUser.save() got an unexpected keyword argument 'update_fields'`）。框架层异常 = 请求已进入业务代码并执行到 `save()`，不是统一拦截层伪造的响应。
2. **同 URL 加无效 Bearer → 401「此令牌对任何类型的令牌无效」**。401/400 稳定二分，排除“400 是固定响应”。
3. **空体 → 字段级 400**（本例 `支付宝账号不能为空`），证明业务校验链完整执行，400 不是早退。

## 4. 同形复现与边界
- `set_wechat_account` 同一形态（400/116B 同一文案）；根级 `/user/detail/{id}/...` 与 `/api/v1/user/detail/{id}/...` 同一 handler。
- **阴性对照**：`setPayPassword` 无头 → 401/77B `Authentication credentials were not provided.` ⇒ 越闸不是全局现象，是该 action 漏挂。
- **阳性对照**：同族 `changeRealName` 无头 → 400/59B `身份证号码不能为空`（进入 handler），带无效 Bearer → 401 ⇒ 该族写操作确实能落库。
- 影响上限：本轮 `user.save(update_fields=...)` 被 `AnonymousUser` 无 save 方法挡住，对自建账号回读前后逐字一致 = **零落库**。不要把它写成“已可改写任意用户收款账户”。

## 5. 为什么仍要报
写 handler 的鉴权门在“缺头”态被整体跳过，且挂在“用户收款账户”这一高价值字段上；同族 `changeRealName` 已证零凭据可真实改任意 id 实名，说明当前只是被框架错误偶然挡住。一旦该 handler 改为 `obj.save()`（不带 `update_fields`）或加 `getattr` 兜底，立刻升级为零凭据改写任意用户支付宝/微信收款账户。同时错误体把 Django 内部异常签名直接抛给未认证客户端，属内部实现信息泄露。

## 6. 失败时的常见原因（排查顺序）
1. 返回 401 而非 400 → 你多发了 `Authorization`（哪怕是空值或垃圾值）；把整条头删掉重发。
2. 走平台 mitm 代理 → TLS EOF/000，全部结论作废；改 `--noproxy '*'`。
3. 只拿到 `{"code":-1,"msg":"...不能为空"}` → 你发的是空体或缺字段，补全字段再看是否走到 `save()`。
4. 打的是 `/api/v1/user/detail/{id}/` 的 GET 而不是 action 后缀 → 那是另一个读接口，不是本条。
5. 换部署后全 action 都 401 → 该部署把中间件改成了全局注册，本条不成立。

## 7. 修复方向
逐个 action 显式挂 `permission_classes=[IsAuthenticated]`（并做基类默认 + 单测覆盖每个 action），不要依赖中间件路径匹配；异常处理统一返回脱敏信封，禁止把 ORM/框架异常文本回显给客户端。