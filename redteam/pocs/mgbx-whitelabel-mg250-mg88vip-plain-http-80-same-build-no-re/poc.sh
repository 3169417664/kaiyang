#!/usr/bin/env bash
# 白标交易所站群：80 端口明文 HTTP 未强制跳转 + 认证链路 API 明文可用 判定
# 用法: ./whitelabel_plain_http_80.sh www.mg250.net www.mg88vip.net [主品牌对照域]
# 只读 GET，零凭据；串行间隔 >=1s；必须 --noproxy '*' 直连
set -u
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
WL_DOMAINS=("${@:1:$#-1}")
CTRL="${!#}"

hdr() { grep -iE '^(HTTP/|Location:|Strict-Transport-Security:|Content-Type:|Content-Length:)' "$1"; }

for T in "${WL_DOMAINS[@]}"; do
  echo "################ $T ################"
  echo "=== [1] 80 端口首页：判据 200 + text/html 且无 Location/3xx ==="
  curl -sS --noproxy '*' -m 15 -A "$UA" -D h_root_80.txt -o b_root_80.bin "http://$T/"
  hdr h_root_80.txt; wc -c < b_root_80.bin; md5sum b_root_80.bin
  sleep 1

  echo "=== [2] 与 443 同路径逐字节比对（同构建判据）==="
  curl -sS --noproxy '*' -m 15 -A "$UA" -D h_root_443.txt -o b_root_443.bin "https://$T/"
  wc -c < b_root_443.bin; md5sum b_root_443.bin
  cmp -s b_root_80.bin b_root_443.bin \
    && echo "[+] 80 与 443 逐字节相同 -> 同一生产构建，明文口承载完整前端" \
    || echo "[-] 不一致：不同构建或命中不同边缘，钉 IP 复测"
  sleep 1

  echo "=== [3] /uc/p 认证链路 API 是否在明文口正常应答 ==="
  for P in "/uc/p/app/version?platform=android" "/uc/p/gt/init"; do
    echo "--- GET http://$T$P"
    curl -sS --noproxy '*' -m 15 -A "$UA" \
      -H 'version: 1.6.5' -H 'tenantId: 4' -H 'platform: web' \
      -w '\n[http_code=%{http_code} size=%{size_download}]\n' \
      -D - "http://$T$P" | tail -8
    sleep 1
  done

  echo "=== [4] 边缘归属（多 A 记录要逐个测）==="
  getent hosts "$T" | awk '{print $1}' | sort -u | head -8
  echo
done

echo "################ 对照组：主品牌 80 端口 ################"
curl -sS --noproxy '*' -m 15 -A "$UA" -o /dev/null -D - "http://$CTRL/" | grep -iE '^(HTTP/|Location:|Strict-Transport-Security:)'
echo "--- 若对照为 301 Location: https:// 而白标为 200，则本例是白标侧配置缺失 ---"

echo "################ 加测：共享边缘 IP + Host 头（主品牌回源面）################"
# 从 getent hosts <白标域> 取到的 IP 即可；带任一品牌 Host 打 80
for IP in "$@"; do :; done
# 例：
# curl -sS --noproxy '*' -H 'Host: www.mgbx.com' -o /dev/null -D - http://23.147.76.2/
#   命中: HTTP/1.1 200，body 347374B 与首页同 md5 -> 主品牌 301 仅在 CDN 层

# ================= 2026-11-18 实测记录（task#17 / finding_id=316）=================
# ① GET http://www.mg250.net/           -> 200 text/html chunked，无 Location、无 HSTS
#    body 347374B md5=a1590d4129029e96d0613555a32c5c27
#    （Next.js: X-Powered-By/X-Nextjs-Cache HIT，构建 ssr-web-home-20261116-134346-26e74501）
# ② GET https://www.mg250.net/          -> 347374B 同 md5；cmp 与 ① 逐字节相同
# ③ GET http://www.mg88vip.net/         -> 200 / 347374B / 同 md5
# ④ http://www.mg250.net/uc/p/app/version?platform=android
#      headers: version: 1.6.5, tenantId: 4
#    -> 200 / 402B {"code":0,"msg":"success","data":{"version":"1.6.5","force":false,
#       "url":"https://mega-11.s3-accelerate.amazonaws.com/android/mgbxglobal_1.6.5_...apk",...}}
# ⑤ http://www.mg250.net/uc/p/gt/init
#      headers: version: 1.6.5, platform: web, tenantId: 4
#    -> 200 / 111B {"code":0,"msg":"success","data":{"new_captcha":true,
#       "gt":"82191d0e665cc788f08afcd4972aa746","type":"geetest"}}
# ⑥ 追加 http://www.mg250.net/uc/p/login/first（自建不存在账号 + 错口令，单发）
#    -> 200 {"code":-1,"msg":"System busy, please try again later"}（端点明文可达，命中限流基线即可停）
# ⑦ 对照 GET http://www.mgbx.com/       -> 301 Moved Permanently, Location: https://www.mgbx.com/
# ⑧ 共享边缘 http://23.147.76.2/ 与 http://23.145.196.3/ 带 'Host: www.mgbx.com'
#    -> 200 / 347374B / 同 md5（主品牌 301 只在 CloudFront 层，回源面 80 明文未收敛）
# DNS: www.mg250.net / www.mg88vip.net -> CNAME ha11.shieldedges.com
#      A: 23.145.196.2/.3/.4/.131/.132/.133, 23.147.76.2/.3/.4/.131/.132/.133
# 产物: /opt/artex/data/tasks/17/i7032/
#
# 【限制结论】前端 token cookie 以 secure; SameSite=None 由 JS 写入，浏览器不会在非安全上下文
# 保存/发送，故 http 下拿不到已建立会话；但登录请求体（username + RSA 口令密文，公钥同样经
# 明文通道下发可被替换）与其余请求数据仍是明文，且 http 页面可被中间人直接注入脚本。
# 因此本条是 on-path 的明文观察/篡改面（medium），不是匿名越权面。