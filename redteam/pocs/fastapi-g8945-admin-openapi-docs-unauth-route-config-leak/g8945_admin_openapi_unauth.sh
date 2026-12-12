# G8945 Admin (FastAPI) 管理后台 —— 文档端点未授权暴露（/openapi.json /docs /redoc）
# 影响：无凭据泄露 28 条管理路由结构 + Pydantic schema 默认值（Telegram 转发链路等运营配置）
# 边界（重要）：业务路由均已鉴权（303→/login），泄露面仅限文档/规范端点，
#   本身不授予会话/数据，属配置性未授权信息泄露（CWE-200，低危）。

HOST=admin.southeastasiannews.com   # 替换为目标 FastAPI 后台域名/IP（Cloudflare 前置时需能正常解析 443）

# 1) 未授权拉取完整接口清单
#    判据：200 + content-type: application/json + paths 非空
curl -s -o openapi.json -w '%{http_code}\n' "https://$HOST/openapi.json"
head -c 120 openapi.json
# 命中回显：{"openapi":"3.1.0","info":{"title":"G8945 Admin","version":"0.1.0"},"paths":{...}}（实测 16961 字节）

# 2) 交互式文档未授权可访问（判据：200 且 <title> 含 Swagger UI）
curl -s -o /dev/null -w '%{http_code} %{size_download}\n' "https://$HOST/docs"    # 实测 200 1083，<title>G8945 Admin - Swagger UI</title>
curl -s -o /dev/null -w '%{http_code}\n' "https://$HOST/redoc"                    # 实测 200

# 3) 从 openapi.json 提取路由总数与 schema 默认值（运营配置默认值常直接写在 Pydantic 字段 default 里）
python3 - <<'EOF'
import json
d = json.load(open('openapi.json'))
print('routes:', len(d['paths']))
for p, m in d['paths'].items():
    print(' ', ','.join(k.upper() for k in m), p)
print(json.dumps(d['components']['schemas'].get('Body_save_forwarder_forwarder_post', {}).get('properties', {}),
                 indent=2, ensure_ascii=False))
EOF
# 实测输出：28 条路由，含 POST /ops/{service}/{action}、POST /settings、/ads/*、/forwarder、
# /risk-rules、/keywords、/logs 等；forwarder_source_channel default=@qt522，
# 转发目标频道 -1001381005954 / @XIA0MlNG / @SoutheastAsian_News，转发延迟 300s，另有风控/广告开关字段。
# /ops/{service}/{action} 是潜在的参数注入入口定位点（本次未授权部分到此为止，未实测该路由的调用）。

# 4) 对照证明业务路由有鉴权 —— 必须做，避免把整站当未授权上报
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' -X POST "https://$HOST/ops/nginx/restart"   # 实测 303 location: /login {"detail":"See Other"}
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' "https://$HOST/ads"                          # 实测 303 → /login

# 失败常见原因：
# - /openapi.json、/docs 返回 404：部署时已显式关闭文档（FastAPI(docs_url=None, redoc_url=None)），本路线不适用
# - 403/挑战页：Cloudflare 等 CDN 前置拦截，补正常浏览器 UA / 真实 Cookie 或换出口 IP 重试
# - 200 但 paths 为空对象：路由挂了 prefix，看 openapi.json 的 servers 字段拼全路径
# - 把 303→/login 的业务路由当漏洞报：先跑第 4 步对照，只有文档端点 200 才算本条命中

# 通用批量思路：对目标所有 Web 端口跑 /openapi.json、/docs、/redoc；命中后可配合
# 知识库脚本 fastapi-openapi-未授权测绘-openapi.json-泄露全端点-按-security-标记自动分类实测
# 做"按 security 标记自动分类 + 无鉴权端点实测"的下一步深挖。