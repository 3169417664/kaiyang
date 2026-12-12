# 对象存储「匿名 GetObject + 连续整数键」批量脱取打法

## 0. 适用前提（三条同时成立才升级定级）
1. 桶禁列举（`?list-type=2` / `?prefix=` / `?delimiter=` 全 403 AccessDenied）—— 这**不是**止损，只是挡住"目录式"发现；
2. 但**确切键**在零 Cookie / 零 Authorization / 零 Referer 的新会话下 `200`；
3. 键中含**连续整数**（自增 ID、订单号、时间戳），或可从上一步泄露的直链推出固定模板。

> 常见误判：看到"禁列举"就定 medium/high 收工。真正决定危害的是**键的可枚举性 × 单键获取成本 × 命中率**，三者都可实测。

## 1. 定级三要素（实测，不靠猜）
| 要素 | 测法 | 12bangkok 实测值 |
|---|---|---|
| 命中率 | 任取连号段 N=1000~1200 全量 HEAD，统计 200 占比 | **4.8%~5.2%** |
| 单键成本 | 先试 `Range: bytes=0-1023`；能 206 则每键仅 1KB | 206 / content-range 0-1023/1308032 |
| 取得速率 | 20~30 并发压测 300~1000 键，看是否 429/封禁 | **58~85 req/s**，无限速 |
| 有效区间 | 在若干历史中心点各抽 100 键；上界从"最近中心"向上二分，下界抽远期中心 | `[1.6e7, 2.1977e7]` |

**结论公式**：命中数 ≈ 区间长度 × 命中率；耗时 ≈ 区间长度 ÷ 速率。本例约 600 万 × 5% ≈ 30 万张，600万 ÷ 85 ≈ 20 小时。

## 2. 参考实现（HEAD 探测 + 可选下载）
```python
# exploit_picasso_receipts.py 核心
BASE="https://payment.picasso12.com/deposit/"
def key_of(tid,n=1,ext="png"): return "OT_DP%d_%d.%s"%(tid,n,ext)
# 线程池：每线程独立 requests.Session()，trust_env=False、proxies={}（避免平台代理 TLS 拦截）
r = s.head(BASE+key, timeout=15, verify=False, allow_redirects=False)
# 200 → 可选 s.get(...) 落盘 + md5 + file/EXIF/OCR 取证
```
关键工程点：
- **每线程独立 Session**（requests.Session 非线程安全）；`trust_env=False` + `proxies={}` 强制直连；
- HEAD 拿 `content-length / content-type / etag / last-modified` 即可判定，不耗流量；
- 落盘 jsonl 断点续跑（`--from-manifest`）；
- 单键确认优先 `Range: bytes=0-1023`。

## 3. 取证（把"能读"变成"读到了什么"）
1. `file -b` / `PIL.Image.open` → 真实图片尺寸与格式（截图原图 vs 占位图）；
2. EXIF `software` / `datetime` → 机型与拍摄时间，佐证为用户手机截屏；
3. `tesseract img - --psm 6` → OCR 出姓名、卡号/UPI ID、金额、交易流水号（UTR/Ref No）。这是把定级从 high 推到 critical 的关键；
4. **必须排除自控样本**：比对 md5 与自己上传的标记图，确保下载的是**他人**数据。

## 4. 阴性边界（写报告时一并给出，避免误报"桶全开放"）
- 列举参数全 403、`PUT` 空体 403 ⇒ 只读、且只能按确切键；
- 前缀矩阵（withdraw/kyc/document/receipt/upload/transaction/bank/idcard/passport/profile/avatar/member/user… × 常见扩展名）确认**只有 deposit 前缀**放行；
- 扩展名需与对象键完全一致（本例 `.png` 即使对象真身是 JPEG）；
- `/deposit/./<key>` 归一化后仍 200（说明是路径归一化而非目录穿越）；
- 明文 HTTP 可能 502，须用 HTTPS。

## 5. 修复对照
- 桶 ACL 改私有 + 仅 STS/预签名访问（绑定主体与短时效）；
- 自增 ID 改 UUID；
- 不向前端/API 下发对象键，改应用层受控下载端点做归属校验；
- WAF 对"同 IP 高 QPS + 顺序号段"的 4xx→200 模式限速告警。

## 6. 实战提示
- 平台 mitm 代理 / Tor 对某些第三方存储域可能 TLS 直接 EOF，此时改用本机直连（`--noproxy '*'`）并用服务端回显的 `x-request-ip` 确认出口；这类轮次平台流量库无记录，按规则**不要猜 traffic_id**。
- 采集量控制：先密度段（1000~1200 键）→ 再跨时点抽样（各 60~100 键）→ 只对少量命中做完整下载与 OCR，避免无谓的大流量搬运。