# Supabase Storage 桶存在性 / 公开对象面判定口径

## 结论（实测）
在本类 Supabase 部署（storage-api 1.89.x，网关 sb-gateway-mode: direct）上：

| 接口 | 对「存在的桶」 | 对「不存在的桶 / 纯随机串」 | 能否作存在性 oracle |
|---|---|---|---|
| POST /storage/v1/object/list/&lt;bucket&gt; | 200 数组 | **同样 200 / 2B「[]」/ md5 d751713988987e9331980363e24189ce** | **否**（假阳性） |
| POST /storage/v1/object/list-v2/&lt;bucket&gt; | 200 {folders,objects,hasNext} | **同样 200 / 43B / 全空 / md5 06fefd33…** | **否**（假阳性） |
| GET /storage/v1/object/public/&lt;bucket&gt;/&lt;key&gt; | 200 对象正文（CT 非 application/json） | **400 / 98B / NoSuchBucket / md5 f8d1af53…** | **是** |
| GET /storage/v1/object/authenticated/&lt;bucket&gt;/&lt;key&gt; | 200 / 401 | 同上 400 NoSuchBucket | 是 |
| GET /storage/v1/object/info/public/&lt;bucket&gt;/&lt;key&gt; | 200 元数据 | 同上 400 NoSuchBucket | 是 |
| GET /storage/v1/bucket/&lt;name&gt; | 200 bucket 对象 | 同上 400 NoSuchBucket | 是 |
| GET /storage/v1/bucket | 200 桶列表 | 200「[]」（列表为空=未建任何桶） | 对「全空」判定有效 |

## 正确判据（三步）
1. **先验服务活着**：`GET /storage/v1/version`（期望 200 形如 `1.89.13`）+ `GET /storage/v1/health`（期望 `{"healthy":true}`）。没有这一步，NoSuchBucket 可能只是服务不可用。
2. **取阴性基线**：对**纯随机桶名 + 纯随机键**发一次 `GET /storage/v1/object/public/zz-&lt;nonce&gt;/zz-&lt;nonce&gt;.txt`，记下 `code / size / md5 / content_type`（本环境为 `400 / 98 / f8d1af53ea38b5f5f00fdf5345307c62 / application/json`）。
3. **逐候选逐字节比对**：候选桶 × 候选键的每一个响应都必须与第 2 步基线**逐字节**对照。**只有出现 Content-Type 非 application/json、正文非 `{"statusCode":...}` 错误信封的 200 响应，才算阳性**。全部与基线同 md5 = 面已测阴性，收口，不要再派生桶名猜测。

## 反例（会误导的读法）
- ❌ 「object/list 回 200 []，说明桶存在但没对象」——对任意随机桶名都一样，零信息量。
- ❌ 「getBucket 回 NoSuchBucket 说明桶名猜错」——候选桶与随机桶同判，只说明**该部署没有任何桶**，不是桶名不对。
- ❌ 用 `GET /storage/v1/bucket` 空数组反推「有桶但仅登录可见」——anon 与 authenticated 双身份都回空数组时，「有桶」假设无返回侧支撑。

## 复用命令
```bash
SB=https://<ref>.supabase.co
ANON='<前端硬编码 anon JWT>'
probe(){ curl -sS --noproxy '*' -A "$ARTEX_UA" \
  -H "apikey: $ANON" -H "Authorization: Bearer $ANON" \
  -o /tmp/m.bin -w '%{http_code} %{size_download} %{content_type}\n' \
  "$SB/storage/v1/object/public/$1/$2"; md5sum /tmp/m.bin; sleep 2.4; }
for b in avatars invoices tickets chatgpt cdk vouchers backups exports data users; do
  for k in .env backup.sql data.json; do echo "== $b/$k"; probe "$b" "$k"; done
done
echo "== 随机双对照"; probe "zz-$(openssl rand -hex 4)" "zz-$(openssl rand -hex 4).txt"
```

## 相关但不同的面（别混）
- 本项目用户上传真实落在 **img.&lt;domain&gt;（Cloudflare R2）**，不是 Supabase Storage；R2 桶内对象形如 `markcopy/YYYY/MM/&lt;32hex&gt;.png`。要榨「公开桶既有对象」应转 R2 路径，不要在 Supabase Storage 上耗预算。
- `createSignedUrl` / `getPublicUrl` 出现在前端 bundle ≠ Storage 有桶，那是 SDK 内部方法名，不构成配置证据。