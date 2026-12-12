# /api/channel/beiy/validate cardCode 类型校验缺失 → 未捕获异常 500 空体

## 适用面
自研代充 / 兑换码平台的「通道校验」族接口（`/api/channel/<通道名>/validate`、`/api/channel/<通道名>/card-detail`）。这类接口通常只判参数「存在且非 null」，未做类型校验，把非字符串真值直接送进字符串处理分支。

## 前置条件
- 无需任何 Cookie / Token / Authorization，公网直连
- `Content-Type: application/json`
- 必须 `curl -sk --noproxy '*'` 直连（走代理易被改写 / 采集不到）
- 串行 ≥3s；只读探测，不提交任何真实兑换凭证

## 步骤与判据

### 0) 先拿基线（必做）
```bash
# 业务基线：合法格式但不存在的卡号（期望业务 404 文案）
curl -sk --noproxy '*' -X POST 'https://<host>/api/channel/beiy/validate' \
  -H 'Content-Type: application/json' -d '{"cardCode":"ZCARD-PROBE-BASE"}'
```
若该发回 `502 {"code":502,...}`，说明上游通道当时超时兜底；**这种状态下所有分支都会坍缩成同一个 502**，类型差分不可判，必须等上游恢复（历史正常态为 `200 {"code":404,...,"message":"兑换凭证不存在"}`）再测。

### 1) 主判据：非字符串真值 → 500 且 0 字节空体
```bash
for b in '{"cardCode":1234567890}' \
         '{"cardCode":["ZCARD-PROBE-ARR"]}' \
         '{"cardCode":{"k":"ZCARD-PROBE-OBJ"}}'; do
  curl -sk --noproxy '*' -X POST 'https://<host>/api/channel/beiy/validate' \
    -H 'Content-Type: application/json' -d "$b" \
    -D - -o body.bin -w '\n[%{http_code} %{size_download}B %{time_total}s]\n'
  md5sum body.bin
done
```
命中特征（三发一致）：
- `HTTP/2 500`
- `content-length: 0`，响应体 0 字节
- 耗时 0.29–0.31s（**不是超时**，与 502 的 30s+ 明确区分）
- 响应头无堆栈、无 SQL/DB 错误串、无字段名回吐

判真：number / array / object 三种非字符串真值全部 500 空体 ⇒ 只判存在性、未判类型，异常未被捕获。

### 2) 阴性对照：null 走缺参分支
```bash
curl -sk --noproxy '*' -X POST 'https://<host>/api/channel/beiy/validate' \
  -H 'Content-Type: application/json' -d '{"cardCode":null}'
# 期望 400 / ~59B {"code":400,"data":null,"message":"缺少 cardCode 参数"}
```
null 与缺字段同走 400「缺少 cardCode 参数」，与上面的 500 形成类型分支差异 ⇒ 500 不是统一兜底。

### 3) 反向对照（排除「随便发都 500」）
- 合法字符串卡号 → 业务 404 文案（或上游 502，见步骤 0）
- 4096 长串 → 与合法串同态（502/业务 404），不触发类型异常
- 含 `\u0000` 的字符串 → 同上，不触发
- SQL 注入形（`'`、`' OR '1'='1`、`%'`、`` ` ``）→ 与基线逐字节同 md5，无分叉

## 危害边界（如实）
- 成立：输入校验 / 异常处理缺陷，单请求即触发未捕获异常，返回 500 空体。
- 不成立 / 未观察到：
  - 无堆栈、无 SQL 语句、无表名字段名、无类型转换文案 ⇒ **不是错误信息泄露**；
  - 未观察到持久化、未做访问控制验证效果、未做批量触发 ⇒ **不构成 DoS 判定**；
  - 未提交真实兑换凭证、未核销、未建单、未枚举卡号。
- 定级：low（若只按「错误信息泄露」口径则为 informational）。

## 常见失败原因
1. **不打基线** → 上游 502 兜底时把「502 全部同形」误判为「类型校验正常」；必须先确认真实业务态可达。
2. **拿 500 当高危** → 空体 500 无信息回吐，只能算可用性/健壮性缺陷，别升级成信息泄露或 RCE。
3. **用 0/""/null 测类型** → 这些会走缺参或默认分支，必须用 number / array / object 这类「非字符串真值」。
4. **走代理** → 平台抓包代理对该类主机常无采集或改写响应，直接得到假阴性；一律 `--noproxy '*'`。
5. **重复打同一入口** → 属低价值单点缺陷，单入口 ≤50 次、验证完即停。