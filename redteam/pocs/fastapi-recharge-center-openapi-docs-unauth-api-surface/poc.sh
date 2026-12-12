# FastAPI /openapi.json + /docs + /redoc 未授权文档暴露 —— 业务接口攻击面地图测绘
# 靶标示例: https://192.252.182.25 （充值中心 API，openapi 3.1.0，2026-11-04 实测）
# 前置条件: 目标 443 可达（本环境经平台代理，直连源站需 --noproxy '*'）；自签证书加 -k
T=https://192.252.182.25

# ① 核心判据：匿名 GET /openapi.json → HTTP 200 且 JSON info.title 非空、paths 非空
curl -sS -k "$T/openapi.json" -o openapi.json -w '%{http_code} %{size_download}\n'
# 本靶实测: 200 / 3842 bytes
# {"openapi":"3.1.0","info":{"title":"充值中心 API","version":"0.1.0"},"paths":{
#   "/":{"get":...},
#   "/api/profile":...,
#   "/api/wallet/bind":...,
#   "/api/wallet/unbind":...,
#   "/api/wallet/approve":...,
#   "/api/wallet/approve/build":...,
#   "/api/wallet/approve/submit":...,
#   "/api/recharge/create":...,
#   "/api/recharge/{order_id}":...}}
# components.schemas 同步泄露请求模型（如 CreateRechargeRequest.amount: number|string），
# 直接给出后续构造请求所需字段名与类型。
python3 -c "import json;d=json.load(open('openapi.json'));print(d['info']);[print(p,list(v.keys())) for p,v in d['paths'].items()];print(json.dumps(d.get('components',{}).get('schemas',{}),indent=2,ensure_ascii=False))"

# ② 确认交互式文档也未鉴权
curl -sS -k "$T/docs"  | grep -o '<title>[^<]*</title>'   # 判据: 200 + <title>充值中心 API - Swagger UI</title>
curl -sS -k "$T/redoc" | grep -o '<title>[^<]*</title>'   # ReDoc 同理

# ③ 挂载位置对照（决定后续打业务接口的路径前缀）
curl -sS -k "$T/api/openapi.json"
# 本靶返回 {"detail":"Not Found"} → 文档仅挂在根路径；业务路由统一前缀 /api

# 原始请求/响应对（供对照）：
#   GET /openapi.json HTTP/2
#   Host: 192.252.182.25
#   （无任何认证头/参数）
#   → HTTP 200, content-length 3842, JSON 如上
#   GET /docs HTTP/2
#   Host: 192.252.182.25
#   → HTTP 200, <title>充值中心 API - Swagger UI</title>

# 失败时的常见原因:
# - 404: 生产关闭了文档路由（FastAPI docs_url=None / openapi_url=None），改试
#   /api/openapi.json、/v3/api-docs、/swagger-ui.html、/redoc
# - 401/403: 网关对文档路由加了鉴权，换出口 IP 或直连源站再试
# - TLS 握手失败: 自签证书未加 -k；或平台代理拦截，加 --noproxy '*'
# - 文档在但 paths 为空: 应用用了 include_router 但未挂业务路由，价值有限

# 后续动作: 以 paths+schemas 为底稿，对每个业务接口做无凭据调用定性:
#   401/403 = 需 token（本靶 /api/* 均为 token 认证面）；422 = 路由可达，
#   且 422 报文本身会泄露字段约束（FastAPI/Pydantic 422 校验回显套路）。
# 本靶泄露的接口面: /api/profile（用户资料）、/api/wallet/bind|unbind（钱包绑定/解绑）、
#   /api/wallet/approve(+build|submit)（授权签名构建与提交）、
#   /api/recharge/create 与 /api/recharge/{order_id}（充值下单/订单查询）。