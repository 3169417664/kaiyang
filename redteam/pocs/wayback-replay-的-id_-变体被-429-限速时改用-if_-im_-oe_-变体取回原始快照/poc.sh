# 1) 先用 CDX 拿准确 timestamp 与 digest（CDX 不受 replay 限速影响，稳过）
curl -sS --noproxy '*' "http://web.archive.org/cdx/search/cdx?url=<HOST>/<PATH>*&output=json&limit=50"

# 2) id_ 被 429 时，按顺序换变体，间隔 >=6s
for V in id_ if_ im_ oe_; do
  curl -sSL --noproxy '*' --compressed -m 90 \
    -H "User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" \
    -H "Accept-Language: zh-CN,zh;q=0.9" \
    "https://web.archive.org/web/<TIMESTAMP>${V}/https://<HOST>/<PATH>" -o "snap_${V}.html" -w "$V HTTP=%{http_code} SIZE=%{size_download}\n"
  sleep 8
done

# 3) 判定：429 且 body 含 "suspected abusive bot traffic" = 限速，不是「无存档」
grep -q "suspected abusive bot traffic" snap_id_.html && echo "id_ blocked, switch to if_"

# 4) 解析 if_ 结果时剔除 Wayback 注入段（否则正则扫描会捞到 bundle-playback/wombat 噪声）
python3 -c "
import re
t=open('snap_if_.html',encoding='utf-8',errors='replace').read()
t=re.sub(r'<script[^>]*web-static\.archive\.org.*?</script>','',t,flags=re.S)
print(len(t))"

# 5) availability API 与 CDX 独立于 replay 限速，被挡时仍可用来证明「存档确实存在」，避免把限速误判成阴性
curl -sS --noproxy '*' "https://archive.org/wayback/available?url=<HOST>/<PATH>"