# 负面情报：崩溃 → Local vars 取密钥，先确认这两道墙

## 场景
DEBUG=True 的 Django/DRF 站点（payments/webhook/资金类微服务），想用非 dict JSON body（[]）、畸形/非 ASCII 签名头、缺尾斜杠等向量触发 technical 500，从 traceback 的 Local vars 读 COINFLOW_*_KEY / *_HMAC_SECRET 等明文。

## 先看两个 setting（一个技术 500/404 页就能读到 Settings 表）
- `REST_FRAMEWORK = {..., 'EXCEPTION_HANDLER': 'apps.core.exceptions.custom_exception_handler'}` → 视图内异常全部被转成通用 JSON 500，无 traceback。
- `DEFAULT_EXCEPTION_REPORTER_FILTER = 'django.views.debug.SafeExceptionReporterFilter'` → 默认过滤器，其 hidden_settings 正则 `API|AUTH|TOKEN|KEY|SECRET|PASS|SIGNATURE|HTTP_COOKIE` 不仅掩 Settings，也作用于 `get_traceback_frame_variables()`，名字带 KEY/SECRET/SIGNATURE 的帧变量同样 `****`。

## 实测判据（task#61 / payments.mt-dev.ue2.monkeytilt.pro）
1. 视图内异常被吞：`POST /api/v1/webhooks/integration/` body=`null` → `HTTP 500 74B {"error":"internal_server_error","detail":"An unexpected error occurred."}`，正文无 Traceback/Local vars。
2. 只有中间件层出技术页：`POST /api/v1/webhooks/coinflow`（缺尾斜杠）→ 100978B technical 500，但 traceback 仅 `django/core/handlers/exception.py`、`django/utils/deprecation.py`、`django/middleware/common.py`，Local vars 只有 exc/get_response/request/response/self/new_path。
3. Settings 表 383 行，COINFLOW_WEBHOOK_VALIDATION_KEY / HMAC_SHARED_SECRET / COINFLOW_API_KEY / STRIPE_WEBHOOK_SECRET 等全部 `********************`。

## 结论
见到上述任一 setting 命中，就不要再把「崩溃向量 dump 密钥」作为主攻方向；额度/签名算法/密钥名仍可从 Settings 键名与 DRF OPTIONS 元数据（视图 docstring）拿到，密钥值需换面（配置管理面、内网只读接口、CI/helm/SealedSecrets、进程/环境变量）。

## 附：同一目标上可用的两个替代观察点
- `OPTIONS /api/v1/webhooks/<ep>/` 匿名返回 DRF 元数据，`description` 即视图 docstring，常直接写明验签算法/密钥名/事件类型（本例：Fireblocks=V2 JWKS detached-JWS over raw body、Stripe=STRIPE_WEBHOOK_SECRET over raw body、integration=bridge_auth/INTEGRATION_CALLBACK_AUTH_MODE）。
- 非 ASCII（0x80-0xFF）签名头可能触发 `hmac.compare_digest` 的 TypeError 被 except 吞成 fail-open：本例 coinflow(Authorization)/gateway-io(X-Signature)/stripe(Stripe-Signature) 返回 200 ack；但连非法 JSON 也 200，说明该分支提前 return、未解析未处理，不能据此认定可投递真实事件。