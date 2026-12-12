# 资产删除后 CDN 边缘仍匿名回放旧内容（缓存不失效）+ 桶禁止匿名列举

来源：task#1 / finding_id=6（verdict=verified、status=confirmed），2026-11-03 对 https://maolong.da-ai.cc 实测。
关联：上传/预签名链路见知识库 `maolong-da-ai-cc-upload-policy-presigned-html-inline-xss`（id=542）。

## 0. 结论

- 控制面删除有效：`DELETE /api/v1/assets/{id}` → 204，`GET /api/v1/assets/{id}` → 404。
- 数据面未失效：公开资产域 `https://daai-asset.da-ai.vip/<object_key>` 无凭据仍 **200 + 完整旧内容**，
  响应头 `x-bdcdn-cache-status: HIT`。
- 用同一 object_key 换一个从未访问过的 query（`?z=9`）→ **404**。说明回源确实已无对象，
  200 完全来自 CDN 边缘缓存 → 是「删除未 purge」，不是源站残留。
- TOS 桶 `daai.tos-cn-guangzhou.volces.com` 对匿名列举一律拒绝：
  `/?list-type=2`、`?list-type=2&prefix=users/`、`?prefix=users/`、`?delimiter=/&prefix=discover/`
  全部 403，body 首行 `<Code>AccessDenied</Code>`；CDN 资产域也无目录索引。
- 组合语义：「已知 object_key 完全公开、未知 object_key 无法枚举」。泄露过的 URL 在 TTL 内始终有效；
  跨用户批量收集只能依赖业务 discover 接口或猜 UUID，不能靠桶 list。

## 1. 前置条件

- 任一账号的 `access_token`（Bearer JWT）。
- 已上传且 `complete` 过的资产，及其 `asset_id` / `object_key`。
- 本机有 HTTP 代理时一律 `--noproxy '*'`。
- 删除前最好先存一份基线（`baseline.body`）用于 `cmp`。

## 2. 复现脚本

```bash
#!/usr/bin/env bash
# usage: ./cdn_orphan_cache_after_delete.sh <JWT> <asset_id> <object_key>
set -uo pipefail
BASE=https://maolong.da-ai.cc
ASSET=https://daai-asset.da-ai.vip
TOS=https://daai.tos-cn-guangzhou.volces.com
JWT=${1:?JWT}; AID=${2:?asset_id}; KEY=${3:?object_key}
C="curl -sS --noproxy *"

# 0) 基线（脚本外做亦可）：$C -o baseline.body "$ASSET/$KEY"

# 1) 删除 → 期望 204
$C -o /dev/null -w 'DELETE => %{http_code}\n' -X DELETE \
   -H "Authorization: Bearer $JWT" "$BASE/api/v1/assets/$AID"

# 2) 详情 → 期望 404
$C -o /dev/null -w 'detail => %{http_code}\n' \
   -H "Authorization: Bearer $JWT" "$BASE/api/v1/assets/$AID"

# 3a) 边缘回放 → 期望 200 + HIT + 旧内容
$C -D orphan.hdr -o orphan.body "$ASSET/$KEY?bust=1"
grep -iE '^(HTTP/|x-bdcdn-cache-status|content-length|content-type)' orphan.hdr

# 3b) 阴性对照：全新 query → 期望 404
for q in "z=9" "z=$(tr -dc a-z </dev/urandom | head -c6)"; do
  $C -o /dev/null -w "GET ?$q => %{http_code}\n" "$ASSET/$KEY?$q"
done

# 3c) 内容一致性
# cmp -s baseline.body orphan.body && echo 'BODY IDENTICAL' || echo 'BODY DIFFERS'

# 4) 桶列举姿态 → 期望全部 403 AccessDenied
for p in "/?list-type=2" "/?list-type=2&prefix=users/" "/?prefix=users/" "/?delimiter=/&prefix=discover/"; do
  echo "GET $p => $($C -o lst.body -w '%{http_code}' "$TOS$p") $(head -c 60 lst.body | tr -d '\n')"
done
```

## 3. 判据

四条同时成立才成立：

1. `DELETE` 204；
2. 紧接着 `GET` 详情 404（排除「删接口假成功」）；
3. 无 Cookie/Authorization 的 `GET <资产域>/<key>?bust=1` → 200，内容与删除前一致，
   且 `x-bdcdn-cache-status: HIT`（或等价缓存命中头）；
4. 同 key 换一个全新 query → 404（证明源站已空，命中的是陈旧缓存而不是对象还在）。

桶不可列举的判据：多种 list 参数组合全部 403 且返回 `AccessDenied`，同时 CDN 目录路径不回 index。

## 4. 失败 / 常见原因

| 现象 | 原因 / 处理 |
|---|---|
| DELETE 404 / 403 | asset_id 不对，或不是该 JWT 所属账号的资产 |
| 3 和 4 都是 200 | 删除没生效 / 源站对象还在（此时是未删，不是缓存问题） |
| 3 和 4 都是 404 | 早已超过 TTL，缓存自然过期；换刚上传的资产复验 |
| 换 query 仍 200 但无 HIT 头 | 该资产域可能不缓存或缓存键含 query，结论降级为「锚 URL 可直读」 |
| list 返回 200 但无 `<ListBucketResult>` | 撞上 SPA/index 回落，不是真可列举 |
| 覆盖同名对象后读到旧内容 | 同样缓存未失效，需要新 key 或等 TTL |

## 5. 影响与利用面

- 下架/脱敏/客诉删除不等于即时失效：已流出的链接在 TTL 内仍可匿名取回原文件（
  上传链路常声明 `Cache-Control: public, max-age=604800`，最长约一周；未见 purge 接口）。
- 误删、错传后「补传修正」也不可靠：同名 key 会被缓存遮蔽，必须换 object_key。
- 审核/合规流程若以「已 DELETE」为结论，会低估暴露窗口。
- 未知 key 不能靠桶 list 补全，收集面依赖 `/api/v1/assets/discover` 之类接口与 UUID 规律；
  反之，一旦 key 泄露即在 TTL 内不可撤回。

## 6. 实机回显（2026-11-03）

```
DELETE /api/v1/assets/<id>  (Bearer)            → 204
GET    /api/v1/assets/<id>  (Bearer)            → 404
GET https://daai-asset.da-ai.vip/users/<uid>/assets/<uuid>.<ext>?bust=1  (匿名)
                                                → 200, x-bdcdn-cache-status: HIT, body IDENTICAL
GET 同 key ?z=9                                 → 404
GET https://daai.tos-cn-guangzhou.volces.com/?list-type=2          → 403 <Code>AccessDenied</Code>
GET .../?list-type=2&prefix=users/                                 → 403
GET .../?prefix=users/                                             → 403
GET .../?delimiter=/&prefix=discover/                              → 403
```

产物：`/opt/artex/data/tasks/1/i35/{orphan.hdr,orphan.body,lst.body,cdn_l.hdr}`。