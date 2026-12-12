# eXlr8 /v1/jobs/enqueue 批量上传：明文 CSV 被受理 + Go DTO 结构体名与字段级 required 校验回显

## 0. 一句话

`POST /v1/jobs/enqueue` 的四个 bulk-upload jobType（`DIGITAL_PRODUCT_BULK_UPLOAD` 等）**接受明文 CSV**（不需要前端那套 AES-128-CBC 密文封装），且解析失败时把内部 Go DTO 名称与字段级错误原样回显：

```
failed to decode CSV: json: cannot unmarshal ... into Go struct field DigitalProductCsvData....
Key: 'DigitalProductCsvData.ProductCode' Error:Field validation for 'ProductCode' failed on the 'required' tag
```

配合 `metrics{totalRows, failedRows, fileSizeBytes}`，等于把「作业真的被受理、按什么 schema 解析、缺哪几列」全部告诉你——是从盲打到定向构造合法批量请求的关键一步。

## 1. 前置条件

- 目标为 eXlr8 / platformExlr8 平台（`{stage|prod}-platform-<brand>.<domain>`），响应头/错误体为 Go 风格。
- 需要一枚能调 `/v1/jobs/*` 的 Bearer（本例为 stage DP_ADMIN 级），以及 `storeId` 头（用站点 slug）。
- 一个可被 worker 读取的 `fileUrl`（S3 绝对 URL，或先用 `/v1/file-upload/upload` 换一个）。
- 全程 `--noproxy '*'` 直连（本族域走平台代理常 TLS 断/改写，是假阴性高发点）。

## 2. 主判据请求

```bash
H=https://stage-platform-<brand>.<domain>
TOK='<BEARER>'
SID='<store-slug>'

# 明文 CSV（故意缺关键列，用来看 schema 回显）
printf 'productcode,productname\nTEST-1,probe\n' > probe.csv

curl -sS -k --noproxy '*' -X POST "$H/v1/jobs/enqueue" \
  -H "Authorization: Bearer $TOK" -H "storeId: $SID" \
  -H 'Content-Type: application/json' \
  -d '{"jobType":"DIGITAL_PRODUCT_BULK_UPLOAD","fileUrl":"<S3 绝对 URL>"}' \
  -w '\n[%{http_code} %{size_download}B]\n'
```

命中回显（节选，真实字段名以目标为准）：

```json
{"jobId":"...","jobType":"DIGITAL_PRODUCT_BULK_UPLOAD","status":"FAILED",
 "metrics":{"totalRows":1,"failedRows":1,"fileSizeBytes":54},
 "details":{"error":"failed to decode CSV: Key: 'DigitalProductCsvData.ProductCode' Error:Field validation for 'ProductCode' failed on the 'required' tag\nKey: 'DigitalProductCsvData.ProductName' ..."}}
```

## 3. 判据速查

| 观测 | 结论 |
|---|---|
| `metrics.totalRows` ≥1 且 `fileSizeBytes` 与上传文件一致 | **明文 CSV 被真实解析**（不是被密文校验提前拒绝） |
| 错误体出现 `DigitalProductCsvData` 等 Go 结构体名 | 内部 DTO 名泄露 |
| 逐字段 `Field validation for 'X' failed on the 'required' tag` | 完整必填列清单泄露（可反向补全 CSV） |
| 补齐 required 后 `failedRows` 下降 / `status` 变 `COMPLETED` | schema 猜对，作业真实执行 |
| 错误为 `failed to decode cipherText: illegal base64 data at input byte 0` | 该 jobType 仍要求密文（VOUCHER 族常见），明文路不通 |

## 4. 各族差异（实测）

- `DIGITAL_PRODUCT_BULK_UPLOAD`：**明文 CSV 直接受理**，回显 `DigitalProductCsvData` + 7 个 required 字段错误。
- CP/DP 上传族：明文可解析，业务列要求 `CPID` / `DPID`。
- `VOUCHER_BULK_UPLOAD`：仍要求密文（先撞 base64 错误再撞字段错误），明文路不通——这一条要如实写进结论，别把「DP 明文可传」外推到券作业。

## 5. 阴性对照（必做）

```bash
# ① 随机 jobType
-d '{"jobType":"ZZZ_NOPE","fileUrl":"<同上>"}'   → 400/404 未知作业类型
# ② 不带 fileUrl
-d '{"jobType":"DIGITAL_PRODUCT_BULK_UPLOAD"}'  → 400 fileUrl required
# ③ 不带 storeId
（去掉 storeId 头）                              → 401/403，证明该头是租户门
```

三条都过，才可断言「jobType 白名单 + fileUrl + storeId 门在位，缺的是 CSV 结构校验与错误文案收敛」。

## 6. 失败时的常见原因

1. **把密文族当明文族测**：VOUCHER 先撞 base64 错误就停手了，会误判「明文路不通」；先确认 jobType 是否属于 DigitalProduct/CP/DP 三族。
2. **`fileUrl` 不是绝对 URL**：缺 scheme+host 会被拒在参数校验层，与 CSV 无关。
3. **storeId 用了数字 ID**：本族要 slug。
4. **作业一直 RUNNING 不返回错误**：worker 侧异步，需再查 `GET /v1/jobs/<id>` 或等 `status` 变 FAILED 才拿到 details。
5. **走平台代理**：该域经常 TLS 断或响应被改写，先 `--noproxy '*'` 复核。

## 7. 影响边界

- 已证：明文 CSV 被受理 + 内部 Go DTO / required 字段清单回显 + 行级 metrics 回显。属信息暴露与错误处理缺陷。
- 未证：能借此写入生产数据面或跨租户读数据（`fileUrl` 的 server-fetch 侧另有条目：CRM 上传桶与 worker 授权桶不同，恒 403 AccessDenied）。
- 处置建议：统一错误文案，禁止把 Go 结构体名与 validator tag 回传到响应；CSV schema 只在服务端日志里记录细节。