# 公开仓库硬编码有效 1inch API Key —— 复现文档

## 1. 前置条件
- 能出网访问 github.com 与 api.1inch.dev
- 无需目标任何账号；无任何前置认证

## 2. 凭据位置
- 仓库：`etherfi-protocol/cash-contracts`（分支 main）
- 文件：`test/getQuote1Inch.ts` 第 5 行
- 内容形态：`ONEINCH_API_KEY = "v0IsPOhQWKrDo7t1IZlOFibcSN41d<REDACTED>"`（明文常量，96 段位 D 结尾的字符串）
- 传播面：该仓库被 21 个公开 fork 镜像，同一 key 在 fork 中可持续读到

## 3. 验活（阴阳对照）

阳性（带 key）：

```bash
curl -sS -o /tmp/pos.json -w '%{http_code}\n' \
  -H 'Authorization: Bearer v0IsPOhQWKrDo7t1IZlOFibcSN41d<REDACTED>' \
  'https://api.1inch.dev/swap/v6.0/1/quote?src=0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE&dst=0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48&amount=10000000000000000'
# → 200
# body: {"dstAmount":"21150777", ...}
```

阴性（去掉 Authorization 头，其余完全一致）：

```bash
curl -sS -w '\n%{http_code}\n' \
  'https://api.1inch.dev/swap/v6.0/1/quote?src=0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE&dst=0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48&amount=10000000000000000'
# → 401
# body: {"success":false,"error":"Unauthorized"}
```

## 4. 判据
- 200 且 body 中有 `dstAmount` 等真实报价字段；
- 同一请求去掉 Authorization 后 401 Unauthorized；
- 两条同时成立 → 200 来自该 key，属真实有效第三方付费凭据，而非接口匿名开放。

## 5. 影响
任何读取该公开仓库（或其 fork）的人都能以目标方账户调用 1inch 生产 API，
消耗目标方在 1inch Dev Portal 的订阅配额/计费额度。不涉及目标自身业务数据。

## 6. 修复建议
- 立即在 1inch Dev Portal 吊销并轮换该 key；
- 改为从环境变量/CI secret 注入，test 与 hardhat 脚本统一走 `process.env.ONEINCH_API_KEY`；
- 对 fork 网络做 key 泄露监控（GitHub 代码搜索 + secret scanning）。
