# eXlr8 批量券作业（VOUCHER_BULK_UPLOAD）永不收敛的 PROCESSING_FILE 僵尸态

## 0. 一句话

`POST /v1/jobs/enqueue` 的 `VOUCHER_BULK_UPLOAD` 作业只有两条终止路径：**解密失败 → FAILED**、**明文符合业务契约 → 逐行处理**。第三条路径——**解密 padding 合法、但明文不是合法券 CSV**——没有出口：作业永久停留在 `PROCESSING_FILE`，`details.error` 为空、`metrics` 全 0，且 `updatedAt` 持续被刷新（被反复重取），没有任何 deadline / cancel / retry / 回收机制。

这意味着任意能入队的主体可以零成本把「不可回收作业」堆进批量上传队列，且平台管理员从 API 上无法区分「正在处理」与「永久卡死」。

## 1. 前置条件

- 目标为 eXlr8 / platformExlr8 平台（`{stage|prod}-platform-<brand>.<domain>`），Go 服务风格错误体。
- 一枚可调 `/v1/jobs/*` 的 Bearer（本例 stage 侧 SUPER_ADMIN；最低能用 enqueue 的角色即可）+ `storeId: <store-slug>` 头。
- 关键输入：**一份密文长度为 16 的倍数、且末块 padding 合法的文件**（例如 `base64(b"\x11"*16)`，约 24 字符）。注意不要用「合法券 CSV」——那会走成功路径；也不要让 padding 非法——那会立刻 FAILED，测不到僵尸态。
- 一个 worker 能读到的 `fileUrl`（走 `PUT /v1/file-upload/upload` 上传后拿到的公开桶 URL 即可）。
- 全程 `curl --noproxy '*'` 直连（本族走平台 mitm 代理常 TLS 断或响应被改写，是本类目标第一假阴性来源）。

## 2. 复现步骤（实测链路）

```bash
H=https://{env}-platform-<brand>.<domain>
TOK='<BEARER>'
SID='<store-slug>'
TS=$(date +%s)
B64=$(python3 -c "import base64;print(base64.b64encode(b'\x11'*16).decode())")

# ── ① 上传探针文件（内容任意，只要 padding 合法；objectName 自选唯一名）
printf '%s' "$B64" > f.csv

curl -sS -k --noproxy '*' -X PUT "$H/v1/file-upload/upload" \
  -H "Authorization: Bearer $TOK" -H "storeId: $SID" -H 'Source: website' \
  -F "objectName=bulkUploads/VOUCHER_BULK_UPLOAD/zz-probe-$TS.csv" \
  -F "accessibilityOfUpload=public" \
  -F "file=@f.csv;type=text/csv"
# 200 → {"fileUrl":"https://<env>-platform-<brand>-public.s3.ap-south-1.amazonaws.com/bulkUploads/VOUCHER_BULK_UPLOAD/zz-probe-<ts>.csv"}

# ── ② 入队（fileUrl 必须是含 scheme+host 的绝对 URL）
curl -sS -k --noproxy '*' -X POST "$H/v1/jobs/enqueue" \
  -H "Authorization: Bearer $TOK" -H "storeId: $SID" \
  -H 'Content-Type: application/json' \
  -d "{\"fileUrl\":\"<上一步 fileUrl>\",\"jobType\":\"VOUCHER_BULK_UPLOAD\",\"uploadedBy\":\"<自己的登录邮箱>\"}"
# 200 → {"jobId":"xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"}

# ── ③ 立刻取详情，之后间隔 10–30 分钟再取（至少跨 30 分钟才谈得上「不收敛」）
curl -sS -k --noproxy '*' "$H/v1/jobs/<jobId>" \
  -H "Authorization: Bearer $TOK" -H "storeId: $SID"

# ── ④ 横向看该 jobType 的存量僵尸
curl -sS -k --noproxy '*' "$H/v1/jobs?limit=200" \
  -H "Authorization: Bearer $TOK" -H "storeId: $SID"
```

### 实测回显（实例）

```json
{"job":{"id":"<jobId>","status":"PROCESSING_FILE",
 "createdAt":"2026-11-12T00:21:36.942Z",
 "updatedAt":"2026-11-12T01:20:12.653Z",
 "details":{"successfulRows":[],"failedRows":[],"error":""},
 "metrics":{"queueTimeMs":0,"processingTimeMs":0,"totalRows":0,
            "successfulRows":0,"failedRows":0,"fileSizeBytes":0}}}
```

队列面：`GET /v1/jobs?limit=200` → total 100 条，`VOUCHER_BULK_UPLOAD` 71 条，Counter({'FAILED': 66, 'PROCESSING_FILE': 5})；5 条僵尸分别挂起 **38min / 59min / 60min / 150min / 150min**，期间 `updatedAt` 持续刷新（01:17–01:20Z 仍在动）。

## 3. 判据（缺一不可）

| 观测 | 结论 |
|---|---|
| 入队 200 且返回 `jobId` | 作业被真实受理，不是参数层拒绝 |
| `status` 依次 PENDING → PROCESSING_FILE 后**数小时不变** | 进入了非终态 |
| `details.error` 恒为空字符串、`successfulRows/failedRows` 均为 `[]` | 不是「跑失败但没报错」，是根本没走到逐行阶段 |
| `metrics.totalRows == 0 && fileSizeBytes == 0` | 文件内容从未被当作业务数据解析 |
| 间隔 30–150 分钟两次 GET，`updatedAt` **变**而 `status` **不变** | 作业被反复重取/心跳刷新，但状态机不前进 → 非「还在解密」 |
| 同批对照：padding 非法的密文 4 秒内 FAILED 且回 `invalid padding value: N` | 证明「卡住」只发生在 padding 合法分支 |

### 必做的阴性对照（不做会误判）

1. **padding 非法对照**：同一 jobType 投一份末字节 padding 非法的密文 → 应数秒内 `FAILED`，`details.error` 含 `failed to decrypt voucher bulk upload data: invalid padding value: N`。若这条也卡住，说明问题不在 padding 分支，得换结论。
2. **合法 CSV 对照**：投一份真正符合券契约的密文 → 应出现非 0 的 `totalRows` 并走向 COMPLETED/FAILED。若连它都进 PROCESSING_FILE，则是队列整体故障，不是本缺陷。
3. **时间基线**：必须在同一天内先记一次「同 jobType 正常作业的处理时长」，再对比僵尸出现后的时长变化（本实例：00:15 同类单 4 秒 FAILED，01:00 后同类要 90 秒以上）。

## 4. 放大面与影响

- **廉价持久占用**：一次触发 = 两条请求（upload + enqueue），不需要有效券数据、不需要真实业务对象、不需要等待；生成的作业无 DELETE / cancel / TTL，无法自行清理。
- **队列污染可见**：实测 100 条可见作业里 71 条都是探针/失败件，正常业务作业的排队时延被拉长（4s → 90s+）。
- **可观测性缺口**：作业 DTO 里没有 `deadline` / `canceledAt` / `retryCount` 字段，调用方（含平台管理员）无法从 API 区分「正常处理中」与「永久卡死」；监控只能靠「updatedAt 变化但 status 不变」这种间接判据。
- **任何已登录且能 enqueue 的主体**都可复现——不要求平台管理员，也不要求券业务权限。

## 5. 诚实边界（写报告时照抄，别夸大）

- **未证** worker 池真的被独占：没有做并发度压测，「占用槽位」依据是同 jobType 处理时延显著拉长（4s → 90s+）＋队列里 66 条 FAILED 探针件与 5 条僵尸共存，属**间接证据**。
- **未测**其他四个明文 jobType（DIGITAL_PRODUCT / CP / DP 变体族）是否同样卡死；只证了 `VOUCHER_BULK_UPLOAD`。
- 僵尸作业本身**不产生也不篡改任何业务数据**（`successfulRows`/`failedRows` 均空），定性是可用性/资源管理缺陷（medium），不是越权或发卡通道。

## 6. 失败时的常见原因

1. **探针 padding 不合法** → 作业秒 FAILED（`invalid padding value`），看到 FAILED 就以为「没有僵尸态」。解决：用 `base64(b"\x11"*16)` 这类「长度 16 倍数 + 末块 padding 合法」的密文；或直接找现成的 16 字节块。
2. **探针明文恰好是合法 CSV** → 作业走正常处理并 COMPLETED，也不会卡。解决：用明显不是 CSV 的随机字节。
3. **只等了几十秒就下结论** → 异步 worker 本来就慢。解决：至少间隔 30 分钟再取一次，并比对 `updatedAt`。
4. **fileUrl 不是绝对 URL / 不是 S3 形态** → 被参数层拒（400），与状态机无关。
5. **storeId 用了数字 ID** → 本族要 slug（前端硬编码的那个）。
6. **走平台 mitm 代理** → TLS 断/响应被改写，先 `--noproxy '*'` 复核。
7. **改了 objectName 但没有唯一后缀** → 覆盖既有对象，可能污染他人数据；探针名务必带随机/时间戳前缀。

## 7. 处置建议（给防守方）

- 在 worker 侧给每个 jobType 设硬 deadline（如 10 分钟）+ 心跳续期；超时直接置 `FAILED/TIMEOUT` 并回收槽位。
- 作业 DTO 增补 `deadline` / `attempts` / `lastHeartbeatAt`，让调用方能区分「处理中」与「卡死」。
- 对 `VOUCHER_BULK_UPLOAD` 增加「解密后必须先通过列契约预检」的快速失败路径（本缺陷的根因就是解密成功后的异常分支没有兜底）。
- 限制同一主体同一 jobType 的并发/日配额，并对长期 `PROCESSING_FILE` 的作业做自动告警。

## 8. 相关条目（避免重复手搓）

- `exlr8-voucher-bulk-upload-cbc-iv-prefix-padding-oracle`：同一端点族的 CBC padding oracle（信息泄露侧）。
- `exlr8-voucher_bulk_upload-padding-oracle-密码学成立但信道成本不可行-每次询问`：把本条僵尸态作为「oracle 信道成本不可行」的核心论据之一；本条则是把僵尸态本身作为独立缺陷来打。
- `exlr8-jobs-enqueue-plaintext-csv-go-dto-field-echo`：同一 enqueue 面的明文 CSV / DTO 回显。
- `kstore-crm-jobs-voucher-bulk-upload-fileurl-serverfetch-hard`：同端点的 fileUrl 服务端取任意对象。