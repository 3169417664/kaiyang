# Spring Boot Actuator 经网关「服务前缀」非预期暴露 —— 探测与判据
#
# 背景：直连 /actuator 被边缘 WAF/CDN 掐断（302 / 403 / 502 / TLS EOF），
#       但网关按服务名前缀（/fe-ex-api、/fe-otc-api …）转发到后端时没有加同样的限制。
#
# 前置条件：
#   - 目标是 Spring Boot（2.x 默认只暴露 health,info；1.x 同形）
#   - 边缘/网关存在「前缀路由」：/<svc>-api/** → 后端服务
#   - 前缀本身在 WAF 白名单里（通常为前端 SPA 调 API 而放行）
#
# 用法：改 BASE 与前缀清单后执行
#   bash actuator_gateway_prefix_probe.sh
#   或把脚本里的 curl 换成 --noproxy '*'（本机有代理时务必加，否则拿到代理页）

set -u
BASE="${BASE:-https://TARGET}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36'

# ---- 0) 先取前缀：从 SPA 主包 / JS 里 grep，或观察任意 XHR 的路径首段 ----
# grep -oE '"/[a-z0-9]+-[a-z]+-api"' app*.js | sort -u
PREFIXES="${PREFIXES:-/fe-ex-api /fe-otc-api}"

probe() {  # $1=path
  local p="$1"
  echo "=== GET $BASE$p"
  curl -sk --noproxy '*' --http1.1 --max-time 15 \
       -H "User-Agent: $UA" -H 'Accept: application/json' \
       -o /tmp/body.$$ -w 'HTTP %{http_code}  len=%{size_download}  ct=%{content_type}\n' \
       "$BASE$p" || { echo "  [net] 连接失败（WAF 掐断/TLS EOF 常见于此）"; return; }
  head -c 600 /tmp/body.$$; echo; echo
  rm -f /tmp/body.$$
}

# ---- 1) 阴性对照：直连根 actuator 通常被拦 ----
probe /actuator/health

# ---- 2) 阳性面：逐个网关前缀 + /actuator ----
for P in $PREFIXES; do
  probe "$P/actuator"          # 关键：看 _links 与 self.href 里的内部主机名
  probe "$P/actuator/health"   # {"status":"UP"}
  probe "$P/actuator/info"
done

# ---- 3) 判断是否只是 health/info（敏感端点未启用）----
for P in $PREFIXES; do
  for E in env heapexport heapdump mappings beans configprops threadexport loggers jolokia prometheus; do
    probe "$P/actuator/$E"
  done
done

# ---- 4) 若 health 有明细，逐个组件确认依赖 ----
# probe /fe-otc-api/actuator/health/redis
# probe /fe-otc-api/actuator/health/db

# ===== 判读 =====
# A. 200 + JSON 含 "_links" 且 self.href = http://<内部主机名>/actuator
#      → 暴露成立；<内部主机名> 就是内部服务名，可用于内网测绘 / SSRF 目标枚举
# B. 200 + SPA HTML（<div id="app"> 之类）
#      → 网关把未知路径兜底给前端，不算命中，换前缀
# C. 404 + application/json {"timestamp":...,"message":"No message available"}
#      → 前缀转发已到达 Spring 但该端点不存在；说明前缀可用，继续试旧路径
#        /health、/info、/env（Spring Boot 1.x 无 /actuator 前缀）
# D. 200 + {"status":"UP"}                                  → health 可读
#    health/<component> 也 200                              → show-details 未关闭，
#                                                            泄露依赖组件方向（redis/db/mq）
# E. 敏感端点全 404 → 影响限于信息泄露，不要继续按 RCE 打
#
# ===== 失败常见原因 =====
# 1) 网关对该前缀只放行 /api/** 之类白名单路径 → /actuator 由网关自身 404，
#    换别的前缀；不要在 /fe-x-api/api/actuator 上浪费请求。
# 2) management.server.port 独立端口 / management.endpoints.web.base-path 改过
#    → 试 /manage/actuator、/actuator/actuator；有独立端口时从前端配置里找。
# 3) Spring Boot 3.x 默认仍只开 health；exposure.include 未配就是本轮上限。
# 4) CDN 对字面量 "actuator" 有规则 → 试 /%61ctuator、大小写变体；
#    网关归一化后仍可能命中，但成功率低于换前缀。
# 5) 本机配置了 http(s)_proxy 而没加 --noproxy '*' → 拿到代理错误页，结论全错。
