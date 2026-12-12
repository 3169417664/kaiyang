# 下载子域遗留测试归档 → 证书/私钥明文外泄（可复现判定流程）

## 结论一句话
静态下载子域 `download.<domain>`（本例为 CloudFront 分发，无鉴权）上遗留的 `test.rar`
可无 Cookie 公开下载，内含 5 组通配符证书及对应 **PEM RSA 私钥**，私钥与证书 modulus 逐项配对成功，
证书 serial 在 CT 日志可核对 → 属真实生产私钥明文外泄。

## 前置条件
- 仅需能访问 `download.<domain>`（本例 CNAME 指向 CloudFront 分发，无 Cookie/Auth/Referer 要求）。
- 本地具备 `curl`、`openssl`、`bsdtar`/`unrar`（RAR5 需 libarchive>=3.x 或 unrar 6+）。
- 只读操作：禁止上传/覆盖/download 之外的行为。

## 步骤

### 1) 枚举遗留归档名
```bash
BASE=https://download.<domain>
for n in test backup bak ssl cert certs nginx www tmp data pack; do
  for e in rar zip tar.gz tgz 7z; do
    code=$(curl -sS -o /dev/null -w '%{http_code}' -I "$BASE/$n.$e")
    [ "$code" = "200" ] && echo "HIT $n.$e"
  done
done
```
命中特征：`Content-Type: application/x-rar-compressed`（或 application/zip）、
`Content-Length` 为几 KB~几百 KB、`Last-Modified` 是几个月/几年前。

### 2) 确认是真文件而不是 SPA 回退/错误页
```bash
curl -sS -D - -o /dev/null "$BASE/test.rar"          # 200 + content-type + content-length
curl -sS -r 0-63 "$BASE/test.rar" | xxd | head -2    # 206 Partial Content
```
判据：首 16 字节为 `52 61 72 21 1a 07 01 00`（`Rar!\x1a\x07\x01\x00`，RAR5）；
zip 为 `50 4b 03 04`。**必须看到 206 + 正确魔数**，否则可能是 CDN 自定义错误页伪装的 200。

### 3) 解包
```bash
curl -sS -o test.rar "$BASE/test.rar" && mkdir -p out && bsdtar -xf test.rar -C out/ && ls -l out/
```
典型条目：`<name>.crt`（~6.5KB） + `<name>.key`（~1.6KB，`-----BEGIN RSA PRIVATE KEY-----`）。

### 4) 私钥↔证书配对（核心判据）
```bash
for k in out/*.key; do
  c="${k%.key}.crt"
  a=$(openssl x509 -in "$c" -noout -modulus 2>/dev/null | openssl md5)
  b=$(openssl rsa  -in "$k" -noout -modulus 2>/dev/null | openssl md5)
  [ "$a" = "$b" ] && echo "MATCH $k" || echo "MISMATCH $k"
done
openssl x509 -in out/<name>.crt -noout -subject -dates -serial -ext subjectAltName
```
MATCH 即证明该私钥确属该证书；再看 SAN 覆盖的域，判断影响面（通配符 `*` 覆盖全部同级子域）。

### 5) CT 日志核对（排除自签/测试伪造）
```bash
curl -s "https://crt.sh/?q=<main-domain>&output=json" | tr ',' '\n' | grep -i -A0 '<serial>'
```
判据：返回的 `serial_number` / `issuer_name` / `not_before` / `name_value` 与泄露证书一致
→ 该证书当年确实是公网真实签发的，不是测试自签。

### 6) 界定实际影响（重要，别夸大）
```bash
echo | openssl s_client -connect <host>:443 -servername <host> 2>/dev/null \
  | openssl x509 -noout -subject -dates -modulus | openssl md5
```
- 与泄露证书 modulus 不同 + 线上证书 notBefore 更新 → **线上已换钥**，泄露私钥对应的证书已过期。
  此时正确表述是：「私钥材料公开可下载 + 泄露证书有效期内的 MITM/冒充能力 + 密钥治理缺陷」，
  **不要**声称可以直接冒充线上站点（那是未验证的推论）。
- 若 modulus 相同且证书仍在有效期 → 影响升级为可直接拦截/冒充该域流量。

## 本次实例（已脱敏的值）
| 项 | 值 |
|---|---|
| 归档 | `https://download.eudemons.com/test.rar`，29857 B，RAR5，Last-Modified 2026-04-28 |
| 条目 | `101nd.cn` / `bbs.851.com.cn` / `bbs.liudj.com` / `download.99.com` / `eudemonsonline.com` 各 .crt+.key（共 10 个） |
| 密钥头 | `-----BEGIN RSA PRIVATE KEY-----`，2048 bit |
| 配对 | eudemonsonline.com/download.99.com 组 modulus MD5 = f602d03289a3628ee87d88e9cf05a017（cert=key，MATCH）；101nd.cn 组 = 26ba7ca144051b248a82c8b40cf193bc |
| 证书 | CN=*.co.99.com，SAN: *.co.99.com,*.99.com,*.cta.99.com,*.download.99.com,*.eo.99.com,*.eudemons.com,*.eudemonsonline.com,*.qahr.99.com,*.server.99.com；ZeroSSL RSA DV SSL CA 2；2026-04-22~2026-07-21；serial D7D66F98AF35B57567E51F5A368E7297 |
| CT | crt.sh 返回 serial 00d7d66f98af35b57567e51f5a368e7297，issuer ZeroSSL RSA DV SSL CA 2，not_before 2026-04-22 |
| 现状 | www.<domain> 已换 DigiCert GeoTrust（2026-10-10~2027-04-26，modulus MD5 12926e3445861499ba995c9bfe573fdb），与泄露 key 不同 → 已过期 |

> 私钥本体不落库、不进报告，只保留 modulus MD5 / serial 这类可公开校验的指纹。

## 常见失败原因
- **只见到 200 就收工**：CDN/SPA 会把 404 回退成 200 的错误页，必须验魔数 + Range 206。
- **忘了 Range 校验**：部分 WAF 会对大文件无 Range 的 GET 直接回 403，反过来说明文件真实存在。
- **modulus 比对时把 .crt 与 .key 搞混顺序**：两个方向都应得到同一 MD5，不一致先怀疑 crt 是链证书（取第 1 张）。
- **只有 crt 没有 key**：那就只是证书公开信息（本就可从 CT 获取），不构成私钥泄露，severity 要降。
- **把过期证书当立即可用**：先做第 6 步现状对照，避免误报 severity。
- **忘了查 CT**：无法排除"内部自签测试证书"，CT 一致性是判定"真实生产私钥"的关键一环。

## 找这类入口的思路
静态下载子域是从主站新闻页/公告页/客户端下载页里 `href` 出来的，通常历史包袱重：
老的测试包、SSL 打包、备份、示例工程常年不清理；且这些子域常直挂 CDN/对象存储，绕过主站 WAF 与应用鉴权。
