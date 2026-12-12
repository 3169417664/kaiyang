## 结论

同一 FastAPI 后端两套前缀时：

- **二代 `/api/openapi/v1/tasks/{id}`**：路由已挂 + 全局 `security:[{ApiKey:[]}]` ⇒ 零凭据稳定 `401/131B {"error":{"code":"invalid_api_key","message":"请提供有效的Bearer API密钥"}}`，且与 id 是否存在/是否本方完全无关（真实 provider task_uuid、自有 job id、随机 uuid、带有效站点 Cookie 四发归一 request_id 后 sha256 完全一致）。
- **一代 `/api/v1/tasks/{id}`**：`openapi1.json`（30 paths）里**没有**这个 operation ⇒ 落到 catch-all，回 `404/106B {"error":{"code":"not_found","message":"记录不存在"}}`，与自造随机 uuid 逐字节同形。

## 判读规则

1. 见 404 `not_found` 先别写「对象不存在」或「IDOR 阴性」——先取两代 `openapi.json` 做 paths 差集，确认该 operation 是否在这一代前缀里注册。
2. `404/not_found` 与 `401/invalid_api_key` 的差异，在同一条 operation 上才有鉴权含义；跨前缀比较无意义。
3. 有效站点会话（haze_session）对 `hz_api_` 域零加成，两套鉴权域不互通；判断跨域越权只需 1 发带 Cookie 的对照。
4. catch-all 文案（`记录不存在`）在后端全局通用 ⇒ 该前缀上所有「按 404 文案区分对象存在性」的历史结论都要复核。

## 复现命令

```bash
# 一代（路由不存在）
curl -sS -k --noproxy '*' --http1.1 -m 20 \
  -H "User-Agent: $ARTEX_UA" -H "Origin: https://<host>" \
  https://<host>/api/v1/tasks/<任意 uuid> -w '\n%{http_code} %{size_download}\n'
# → 404 106 {"error":{"code":"not_found","message":"记录不存在","request_id":"…"}}

# 二代（ApiKey 中间件先于查找）
curl -sS -k --noproxy '*' --http1.1 -m 20 \
  -H "User-Agent: $ARTEX_UA" -H "Origin: https://<host>" \
  https://<host>/api/openapi/v1/tasks/<任意 uuid> -w '\n%{http_code} %{size_download}\n'
# → 401 131 {"error":{"code":"invalid_api_key","message":"请提供有效的Bearer API密钥",…}}
```

## 归一化后比对（去 request_id 再哈希）

```bash
sed -E 's/"request_id":"[0-9a-f]+"/"request_id":"X"/' resp.body | sha256sum
```