#!/usr/bin/env bash
# 阿里云 OSS 静态托管桶：判定「已知对象匿名直读 + CORS 任意源放行」，并对照列举/写入是否也开放
#
# 适用场景：目标站点的前端资源托管在 OSS 桶上（页面里的 <script src>/<img src>/接口配置路径
#           全部指向 <bucket>.oss-accelerate.aliyuncs.com 或 <bucket>.oss-<region>.aliyuncs.com）。
#           此类桶通常给「公共读」是为了让浏览器直接取资源 —— 公开读本身是设计，价值在于
#           沿已知路径拿到「非资源类」文件（加密站点配置、运营公告、后台/代理入口页、JS chunk）。
#
# 用法：BUCKET=<bucket名> bash oss_anon_object_read.sh
#      REGION 默认 oss-cn-hongkong；BUCKET 只填桶名（不含域名后缀）
#
# ---------------------------------------------------------------- 0) 先定性
B="${BUCKET:?must set BUCKET (bucket name only, e.g. abcd12-2778-ppp)}"
REG="${REGION:-oss-cn-hongkong}"
OUT="${OUT:-./oss_read_out}"; mkdir -p "$OUT"
BASE="https://$B.oss-accelerate.aliyuncs.com"

curl -sS -D- -o /dev/null --max-time 15 "$BASE/" | sed -n '1,5p'
# 判据：出现 Server: AliyunOSS  → 确认是 OSS，继续。
#       出现 <Code>SecondLevelDomainForbidden</Code> → Host 写错，必须用三级域名 <bucket>.oss-<region>.aliyuncs.com
#       出现 <Code>NoSuchBucket</Code> → 桶名拼错或桶已删

# ------------------------------------------------- 1) 已知路径对象直读（主证据）
# 路径来源：首页 HTML / 主 JS 里的字面量（config_data.json、*.json、/agent/、/assets/*.js …）
for P in \
  cocos/config_data.json \
  cocos/maintain-time-default.json \
  agent/ ; do
  N=$(echo "$P" | tr '/' '_')
  printf '%-40s ' "$P"
  curl -sS -D "$OUT/$N.hdr" -o "$OUT/$N.body" --max-time 20 \
       -w 'HTTP=%{http_code} SIZE=%{size_download} CT=%{content_type}\n' "$BASE/$P"
done
# 判据：HTTP=200 且 CT 与扩展名一致（.json→application/json，/→text/html），并且 hdr 里有
#       Content-Md5 / Etag / Last-Modified —— 三者齐备说明是桶内真实对象而非 SPA 回落页。
#       浏览器取到的就是同一份字节，任何匿名客户端都可复现。

# 抽查一段内容确认业务价值（配置里的域名、siteCode、客服链接、图片上传路径）
head -c 400 "$OUT/cocos_maintain-time-default.json.body" 2>/dev/null; echo
# 密文配置需离线解密：路径 /cocos/config_data.json 是 base64 密文，密钥在前端 bundle 里
#（见知识库「obfuscator.io 字符串数组还原 / 前端 AES 密钥派生」条）

# --------------------------------------------------------- 2) CORS 任意源放行
curl -sS -D- -o /dev/null --max-time 15 -X OPTIONS \
  -H 'Origin: https://evil.example' -H 'Access-Control-Request-Method: PUT' \
  "$BASE/cocos/config_data.json" | grep -i '^access-control'
# 再复测一条真实 GET，确认 ACAO 不是只在 preflight 上出现
curl -sS -D- -o /dev/null --max-time 15 -H 'Origin: https://evil.example' \
  "$BASE/cocos/config_data.json" | grep -i '^access-control'
# 判据：Access-Control-Allow-Origin: *  → 任意第三方页可用 XHR/fetch 跨域读完所有公开对象
#       注意 ACAO:* 是公共读桶的常规配置，不等于可写；Allow-Methods 里列出 PUT 也只代表预检通过

# ------------------------------------------- 3) 对照：列举 / bucket 级接口 / 写入
# 三个 Host 语义不同，别混用：
#   oss-accelerate.aliyuncs.com  → 加速域名，只服务对象 GET；bucket 级接口（?acl 等）会回
#                                  AccessDenied "The bucket you access does not belong to you."
#   oss-<region>.aliyuncs.com    → 区域域名，可打 ?acl/?policy 等 bucket 级接口
#   oss-<region>-internal / 自定义 CNAME → 仅内网 / 需绑定
curl -sS -D "$OUT/list.hdr" -o "$OUT/list.body" --max-time 20 \
     "https://$B.$REG.aliyuncs.com/?prefix=&delimiter=/&max-keys=100"
grep -c ListBucketResult "$OUT/list.body"
# 判据：0 且 CT=text/html → 匿名不可列举（返回的是 index.html，SPA 静默回落，状态码仍是 200，勿误判）
#       含 <ListBucketResult> → 桶可列举，直接按 <Key> 取全量对象

curl -sS -o "$OUT/acl.body" -w 'ACL HTTP=%{http_code}\n' --max-time 15 \
     "https://$B.$REG.aliyuncs.com/?acl"

PROBE="write-probe-$RANDOM$RANDOM.txt"
echo 'AUTHZ_PROBE' > /tmp/_probe
curl -sS -o "$OUT/put.body" -w 'PUT HTTP=%{http_code}\n' --max-time 20 -X PUT \
     -H 'Content-Type: text/plain' --data-binary @/tmp/_probe "$BASE/$PROBE"
# 判据：200/204 → 可匿名写，进去后立即 DELETE 回滚；403 AccessDenied → 只读，改走「投毒/托管」思路
# 失败一律把 body 打出来看 <Code>：AccessDenied=bucket acl 拒；SecondLevelDomainForbidden=Host 写错

echo "--- 产物在 $OUT"