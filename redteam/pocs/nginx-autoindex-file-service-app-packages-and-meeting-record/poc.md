# nginx autoindex 未关闭 → 文件服务全量枚举 / 匿名下载

## 1. 前置条件
- 目标是一台静态文件服务（常见用途：APP 分发包 .apk/.ipa、广告素材、导出文件、会议录像）。
- 公网可达，路径无需认证。
- 本机若有 http_proxy / https_proxy，所有 curl 必须加 `--noproxy '*'`，否则代理可能返回自己的错误页 → 假阴性。

## 2. 判据（三步，全部只读）
### 2.1 根目录是否开启 autoindex
```bash
curl -sS --noproxy '*' -D - 'https://<FILE_HOST>/' | head -40
```
命中特征：
- `HTTP/1.1 200 OK`
- `Content-Type: text/html`
- 正文 `&lt;title&gt;Index of /&lt;/title&gt;`
- 条目形如 `&lt;a href="xxx.apk"&gt;xxx.apk&lt;/a&gt; 22-Jun-2026 06:04 321M`

### 2.2 子目录可否逐层列举
```bash
curl -sS --noproxy '*' 'https://<FILE_HOST>/&lt;dir&gt;/' | grep -oE 'href="[^"?]+"'
```
判据：子目录同样返回 `Index of /...`；目录项以 `/` 结尾，文件项带扩展名。

### 2.3 具体文件可否匿名读取（用小文件/元数据证明）
```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  'https://&lt;FILE_HOST&gt;/&lt;dir&gt;/metadata.json'
# 大文件不要整包下载，只验存在性：
curl -sS --noproxy '*' -r 0-1023 -o /dev/null -w '%{http_code} %{size_download}\n' \
  'https://&lt;FILE_HOST&gt;/&lt;file&gt;.apk'
```

## 3. 一键枚举脚本
```bash
#!/usr/bin/env bash
# usage: ./autoindex_enum.sh https://file.example.com [max_depth]
set -u
BASE="${1:?usage: $0 https://host [max_depth]}"; BASE="${BASE%/}"
MAX="${2:-2}"
UA='Mozilla/5.0'
fetch() { curl -sS --noproxy '*' -m 20 -A "$UA" "$1"; }

root=$(fetch "$BASE/") || exit 1
if ! grep -qi '<title>Index of' <<<"$root"; then
  echo "[-] $BASE/ 未开启 autoindex（或前置 WAF/CDN）" >&2
  exit 1
fi
echo "[+] autoindex: $BASE/"

# 输出：目录路径 / 文件路径
walk() {
  local url="$1" depth="$2" body nm
  body=$(fetch "$url") || return
  # 目录（以 / 结尾）
  while IFS= read -r nm; do
    echo "DIR  ${url}${nm}"
    [ "$depth" -lt "$MAX" ] && walk "${url}${nm}" $((depth+1))
  done < <(grep -oE 'href="[^"?][^"]*/"' <<<"$body" | sed 's/^href="//;s/"$//' | grep -v '^\.\./$' | sort -u)
  # 文件
  grep -oE 'href="[^"?][^"]*[^/]"' <<<"$body" | sed 's/^href="//;s/"$//' | sort -u | while read -r nm; do
    echo "FILE ${url}${nm}"
  done
}
walk "$BASE/" 1
```

## 4. 常见假阴性 / 误判
- **403 / 404**：不是 autoindex，别当命中；403 常见于 `autoindex off` 或 `deny all`。
- **目录 403 但具体文件 200**：仍是暴露面，只是文件名需从 App、前端 JS、日志、备份里获得，不是"没洞"。
- **前置 CDN/WAF**：先看 `Server` 头与错误页指纹，再考虑证书 SAN / 历史 DNS 找源站 IP 直连复核；CDN 常对目录列表做缓存或改写。
- **大文件全量下载**：不要做。用 `HEAD`/`Range: bytes=0-1023` 证明可读即可。
- **只做只读枚举**：下载并逆向安装包属于下一阶段动作，注意授权范围与流量成本。

## 5. 命中后的延伸方向
- 安装包 → 客户端逆向（硬编码域名、API 密钥、签名算法），可接 KB 中 APK/RN/Hermes 逆向条目。
- 会议录像目录 + metadata.json → `meeting_url` 可指向会议业务域名，按"业务系统入口"另开面评估；metadata 里的 `participants` / `share` 可判断是否存在用户级数据。
- 广告素材目录 → 常含未上线活动、渠道投放信息。