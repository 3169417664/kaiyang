# Payload CMS 集合写面统一 403 掩码判死法（/api/imports 导入写原语不成立）

> 用途：想拿「匿名导入」当写原语（写库 / 投毒 / 触发出款）之前，先用本清单判死，别在死路上反复构造 body。
> 适用：Payload CMS（任意版本）+ `@payloadcms/plugin-import-export`，`imports` 集合已注册。

## 结论（已证否）
- 匿名 `POST /api/imports`、`PATCH /api/imports/{id}` **不可写**：被**集合级 ACL** 统一拦截。
- 特征：`403` / 固定 **70B** / 固定 **md5 a022617ae75020bd4f44d0240bfd0edf**，与任意其它受控集合（如 `/api/users`）的拒绝响应**逐字节同形**。
- 不存在「字段级拆分绕过」空间：换字段、换体、换 id 都同形。
- 不存在「未挂载误判」：`OPTIONS /api/imports` 返回 `200 / 2B {}` + `access-control-allow-methods: PUT,PATCH,POST,GET,DELETE,OPTIONS`，集合是**真实挂载**的，403 来自 ACL。

## 三步判死
### 1) 基线掩码 + 跨集合同形比对
```bash
# 目标写面
curl -s -k --noproxy '*' -o b_imports -D h_imports \
  -w '%{http_code} %{size_download}\n' \
  -X POST "https://<cms-host>/api/imports" \
  -H "Content-Type: application/json" --data '{"fileData":123}'

# 对照：一个必然受控的集合
curl -s -k --noproxy '*' -o b_users -D h_users \
  -w '%{http_code} %{size_download}\n' \
  -X POST "https://<cms-host>/api/users" \
  -H "Content-Type: application/json" --data '{"fileData":123}'

md5sum b_imports b_users
```
判据：两者都是 `403 / 70B` 且 **md5 完全相同** → 集合级 ACL 掩码成立。
反例：若 imports 返回 200/201，或返回与 users 不同的报错文案（如字段级 `"The following field is invalid"`），说明写面真有洞，改走正向验证。

### 2) 判「真实挂载」而非「路由不存在」
```bash
curl -s -k -X OPTIONS "https://<cms-host>/api/imports" -i
```
判据：`200 / 2B {}` + `access-control-allow-methods` 含 `POST,PATCH,DELETE` ⇒ 集合真实挂载，403 来自 ACL。
若 `404 Route not found` ⇒ 插件未装 / imports 未注册，**直接换目标**，不要归类为「被拦」。

### 3) 换体不换命（穷举 body 形态）
用 7 种体各打一遍：`{}`、`{"fileData":123}`、`{"collectionSlug":"faqs"}`、含 `fileData` 的合法 base64 体、加 `format:json`、加 `importMode:insert`、加 `importMode:update`。
再 `PATCH /api/imports/999999999` 带 `{"status":"pending"}`。
判据：全部响应逐字节一致（同码/同长/同 md5）⇒ 无 id 存在性分层、无字段级差异，判死。

## 前端静态佐证（省一轮盲打）
抓后台 chunk，搜 `ImportSaveButton`：
- 若它自身**不含 fetch**，只渲染 Payload 标准 `SaveButton` → 导入提交 = `imports` 集合的**标准 REST 保存**，不存在独立导入提交路由。
- 再全 chunk 搜 `/api/imports`、`import-export/import` 等字面量，确认无旁路端点。

## 已探明不存在的路径（直接跳过）
```
/api/imports/import        → 404
/api/imports/start         → 404
/api/faqs/import           → 404
/api/import-export/imports → 404
```

## 失败判读表
| 现象 | 含义 | 处置 |
|---|---|---|
| 403 / 70B / 与 users 同 md5 | 集合 ACL 掩码 | 判死，换面 |
| 404 Route not found | 插件未装 / 集合未注册 | 换目标 |
| 200 + HTML | 打在 SPA / CDN fallback | 找真实 CMS API 主机 |
| 502 / 16B `error code: 502` | 反代或 CF 丢了 body（`--path-as-is` 走 `../` 前缀高发） | 直连源站重测 |
| 200/201 + 数据 | 写原语成立（本清单不适用） | 转正向利用 |

## 边界
即使写面成立，也需确认写入是否触发业务副作用（如调账、生成导出任务）；本条只否证「匿名导入写库」，不否证「有凭据后导入写库」。