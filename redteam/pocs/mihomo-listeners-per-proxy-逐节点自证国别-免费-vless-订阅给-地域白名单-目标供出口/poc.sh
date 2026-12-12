# 1) 离线解析订阅，抽出国别关键词命中的节点，生成 nodes.yaml
#    关键：每个节点一个独立 socks 监听，proxy 指向节点名（mihomo listeners 支持 proxy 字段）
# mixed-port: 17900 / mode: global / allow-lan: false / external-controller: 127.0.0.1:17891
# proxies: [原样保留订阅里的 proxy block]
# listeners:
#   - {name: L17913, type: socks, port: 17913, listen: 127.0.0.1, proxy: '🇭🇰[www.v2nodes.com] vless-HK-1... #3', udp: false}

# 2) 起 mihomo（Windows 绝对路径）
# D:\Atrex\ARTEX\ARTEX\app\data\tools\mihomo\mihomo-windows-amd64.exe -f nodes.yaml -d .

# 3) 逐监听自证国别（1 发/节点，2.2s 间隔）
for p in 17910 17911 ...; do
  curl.exe -s --max-time 10 --socks5 127.0.0.1:$p "http://ip-api.com/json?fields=status,country,countryCode,query"
done

# 4) 对地域白名单目标走三控闸门（URL 写 IP 字面量 + Host 头，只用 --socks5）
curl.exe -s -k --max-time 20 --socks5 127.0.0.1:17913 -o login.html -D login.hdr \
  -H "Host: <tenant>.example.com" -H "User-Agent: $UA" "https://<target-ip>/Member/Login"
curl.exe -s -k --max-time 20 --socks5 127.0.0.1:17913 -o vcode.bin -D vcode.hdr \
  -H "Host: <tenant>.example.com" -H "Accept: image/*" -H "Referer: https://<target-ip>/Member/Login" \
  "https://<target-ip>/Free/VCode"
curl.exe -s -k --max-time 15 --socks5 127.0.0.1:17913 -o neg.html -w "%{http_code}\n" \
  -H "Host: <tenant>.example.com" "https://<target-ip>/zz9nx-artex-not-exist9"

# 5) 稳定性：重复 /Member/Login，同一 SHA1 才算 lock；出现 rc=35/000 先停 15s 再试，别急着判死
#    判读：节点自身可用（经同 listener 打 https://api.ipify.org 回真实出口 IP）+ 目标 000 ⇒ 是节点到目标的握手抖动，不是 IP 封禁