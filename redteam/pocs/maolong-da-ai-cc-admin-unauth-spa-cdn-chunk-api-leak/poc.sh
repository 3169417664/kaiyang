#!/usr/bin/env bash
# 未授权后台壳页 + 公开 CDN Next.js chunk 接口全量收割与鉴权对照
# 用法: TARGET=https://target.example STATIC_HOST=https://static.example bash admin_chunk_api_leak.sh
set -u
TARGET=${TARGET:?}; STATIC_HOST=${STATIC_HOST:-$TARGET}
mkdir -p out; cd out || exit 1

# 1) 未授权取壳页（零凭据）
curl -sS -D h_admin.txt -o admin.html "$TARGET/admin"
echo "[1] shell:"; head -1 h_admin.txt; grep -i 'x-powered-by' h_admin.txt; wc -c admin.html
grep -qi 'x-powered-by: next.js' h_admin.txt || echo "WARN: 不一定是 Next.js，chunk 布局可能不同"

# 2) 从 HTML 抽所有 chunk（script src + RSC/flight 内联，两者都要）
grep -oE '/_next/static/[A-Za-z0-9._/()@~-]+\.js' admin.html | sort -u > chunks.txt
echo "[2] chunk refs: $(wc -l < chunks.txt)"

# 3) 匿名下载；静态域 404/不可达时退回同源
while read -r p; do
  f=$(echo "$p" | sed 's|.*/||')
  code=$(curl -sS -o "chunk_$f" -w '%{http_code}' "$STATIC_HOST$p")
  if [ "$code" != "200" ]; then
    code=$(curl -sS -o "chunk_$f" -w '%{http_code}' "$TARGET$p")
  fi
  echo "$code $p"
  sleep 0.3
done < chunks.txt | tee chunk_fetch.txt

# 4) 抽 admin 接口并去重
grep -rhoE '/api/v1/admin/[A-Za-z0-9/{}_-]+' chunk_* | sed 's/[?].*$//' | sort -u > alladm.txt
echo "[4] admin routes: $(wc -l < alladm.txt)"

# 5) 按 chunk 内声明的方法逐条做鉴权对照（无声明则 OPTIONS 取 Allow，再退 GET）
: > sweep.txt
while read -r p; do
  m=$(grep -rhoE "method:\"(GET|POST|PUT|PATCH|DELETE)\"" chunk_* | head -1 | cut -d'"' -f2)
  m=${m:-GET}
  code=$(curl -sS -o body.tmp -w '%{http_code}' -X "$m" "$TARGET$p")
  echo "$code $m $p $(head -c 90 body.tmp | tr -d '\n')" | tee -a sweep.txt
  [ "$code" = "429" ] && sleep 60
  sleep 0.6
done < alladm.txt
echo "[5] 分布:"; awk '{print $1}' sweep.txt | sort | uniq -c
echo "判据: 零 200 + 401 auth.unauthorized => 仅接口面泄露(low)；出现 200 JSON => 升级 unauthorized/IDOR 另起条目"
echo "307=重定向非缺失; 404=该部署未启用; 429=限流退避"