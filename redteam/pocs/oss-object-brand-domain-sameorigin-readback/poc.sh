# 零凭据写入的 OSS 对象经站点自有品牌域名同源回读（读腿闭环 + 边界判定）

## 0. 本条定位

写入腿（怎么把对象写进生产桶）见 kb#29025 / kb#682 / kb#554 / kb#608。
**本条只解决读腿**：写进去的对象，除了 OSS 直链，还能不能从**站点自己的域名**读到？

答案是能，且字节与桶内完全一致 ⇒ 构成「未认证内容托管在品牌可信域名下」。
但边界很硬：私有目录仍 403、非图片格式服务端硬拒 ⇒ **无同源脚本执行**。

## 1. 前置条件

- 已有一条零凭据写入链路产出的对象 key（本例 `/feedback/upload/` 与 `/claim/upload/` 两条独立链路各一枚）
- 读回侧**零前置**：零 Cookie、零 token、零签名，纯匿名 GET
- `curl -sk --noproxy '*'` 直连（该族经平台代理常见 TLS 握手失败 → 假阴性）
- 串行 ≥1.5s

## 2. 复现步骤

### ① 基线：证明「按 key 直穿桶对象」而非 SPA 兜底

```bash
H='https://<brand-host>'
# 先用一个站点既有对象做基线（可从页面 img/src 里挑一枚）
curl -sk --noproxy '*' -D - -o base.bin "$H/siteadmin/upload/img/<known>.png"
md5sum base.bin
```

判据：`200` + `content-type: image/png` + `etag` 去掉引号转小写后**等于**正文 md5 + `x-oss-object-type: Normal`。
出现 `x-oss-*` 头就说明响应来自 OSS，而不是本地 SPA 兜底页。

### ② 决定性：零凭据写入的两条链产物都能经品牌域读回

```bash
curl -sk --noproxy '*' -D - -o fb.bin "$H/feedback/upload/<key1>.png"
md5sum fb.bin

curl -sk --noproxy '*' -D - -o cl.bin "$H/claim/upload/<key2>.png"
md5sum cl.bin
```

判据（逐项都要对）：
- `200` + `content-type: image/png`
- `etag` == `md5(body)` == `x-oss-meta-oss3-content-md5`
- `last-modified` 与写入时刻吻合
- 两条不同 action / 不同目录的对象都成立（排除单点特例）
- 写入后短时间内即可读（证明服务的是桶实时内容，不是旧快照）

实测样例：`/feedback/upload/...png` → 200 / 1841B / `etag "FD419657700C9892867E66324E0BD6E6"` == md5 == `x-oss-meta-oss3-content-md5`；`/claim/upload/...png` → 200 / 1523B / etag == md5。

### ③ 阴性对照：排除「任意路径都回同一份内容」

```bash
curl -sk --noproxy '*' -D - -o neg.bin "$H/feedback/upload/qaRnd$(date +%s).png"
```

判据：`404` + 站点自有 404 页（本例 `<title>404</title><script>location.href='/'</script>`，310B），且响应头可能带 `x-oss-meta-version`（该 404 页本身也是桶内对象）。
**存在键 200/image、不存在键 404/站点404页，两档分明** ⇒ 不是 catch-all 假阳性。

## 3. 边界一：私有目录仍受 ACL 保护

```bash
curl -sk --noproxy '*' -D - -o kyc.bin "$H/siteadmin/private/kyc/<key>.png"
```

判据：`403` + `application/xml` + `<Code>AccessDenied</Code>` + `<Message>You do not have read permission on this object.</Message>`。
⇒ 同源代理只镜像「桶的公有读」这一层权限，**不能扩大为读取他人实名证件**。这一条必须写进报告，否则会被高估。

## 4. 边界二：主动内容托管不成立（关键判死）

服务端对后缀与内容做**真实格式校验**，并对合法图片做**确定性重编码**。

```bash
# 零凭据 + 设备头族 + Image-Validation-Mode: loose
curl -sk --noproxy '*' -X POST "https://<api-gateway>/hall/api/backstage/customer/uploadFile" \
  -H 'siteCode: <n>' -H 'currency: CNY' -H 'language: zh-CN' -H 'platformType: 5' \
  -H 'domain: <主站域>' -H 'x-data-mode: plain' -H 'Image-Validation-Mode: loose' \
  -F 'uploadfile=@probe.svg;type=image/svg+xml'
```

判据：`200` + `{"errorCode":4112416,"code":416,"msg":"您上传的文件格式或者文件大小不符合"}`。
同族实测 `x.html` / `x.svg` / `x.txt` 全 416，HTML 内容伪装 `.png` 同样 416；合法 PNG 则被重编码（1820B→1841B、387B→375B）。

⇒ 品牌域上**只能托管栅格图**，没有任何可放置 svg/html/js 的路径 ⇒ 无同源脚本执行、无 Cookie 获取、无「页面」形态的钓鱼。

## 5. 响应头硬化面（如实记录，不单独定级）

图片响应：无 `X-Content-Type-Options: nosniff`、无 `Content-Disposition: attachment`、无 CSP；`content-type` 恒取对象元数据 `image/png`；`cache-control: max-age=86400, immutable, stale-while-revalidate=86400, public`（可被边缘缓存 24h）；`access-control-allow-origin: *`。
现代浏览器不会把 `image/png` 嗅探成 HTML，故缺 `nosniff` 只是配置缺口，不构成 XSS。

## 6. 影响与定级（medium，不放大）

**已证**：
- 零凭据写入的两条独立链路产物（两个不同目录）都能经站点自有可信域名 `200` 读回，字节与桶内逐字节一致
- 服务的是实时桶内容（写入后即读）
- 可被边缘/浏览器按 24h immutable 缓存，内容在品牌域上长期可引用

**未证 / 不成立**：
- 无法在该域名下放置任何主动内容（svg/html 全 416，图片被重编码）
- 私有目录 403，读不到他人敏感对象
- 无凭据泄露、无服务器控制权

影响实质：未认证方可把任意（合规图片）内容托管在品牌可信域名下，形成「品牌域名图片托管」面 —— 可用于伪造客服/收款二维码截图、伪造活动物料等社工素材的可信 URL，叠加无限量写入构成存储与品牌信任滥用。故 medium 而非 high。

## 7. 失败原因速查

| 现象 | 原因 / 处理 |
|---|---|
| 200 但正文是 SPA 首页 HTML | 打的是前端域而非按 key 直穿的镜像；比对正文长度与 md5，看响应有无 `x-oss-*` 头 |
| 403 AccessDenied | 该 key 在私有目录（如 `siteadmin/private/kyc/`），ACL 正常生效，不是复现失败 |
| 404 + 站点 404 页 | key 拼错或对象已过期/被清理；回写入侧重新取 fileLink |
| 404 且是统一错误页（非桶内 404 对象） | 该前缀未做反代；改走 OSS bucket 直链判读 |
| `etag` 与 md5 不等 | 响应被中间层压缩/改写（走了 mitm 代理），或读到的是另一份对象 |
| TLS 握手失败 / 000 | 走了平台代理；`-sk --noproxy '*'` 直连 |
| 上传 .svg 得到 416 | 这是**预期结果**，不是失败 —— 正是「主动内容托管不成立」的证据 |

## 8. 纪律

只读 GET 判定为主；写入侧只做一次格式拒绝判定，不批量灌写、不投递真实证件、不尝试跨对象读取。