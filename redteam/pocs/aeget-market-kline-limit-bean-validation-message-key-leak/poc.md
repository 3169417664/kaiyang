# aeget.com market 行情 kline/cache：limit 越界 → Bean Validation 消息键原样回显

## 结论

匿名 GET `/futures/fapi/market/v1/public/q/kline/cache`，当 `limit` 超过服务端 `@Max(1500)` 时，
返回体是**未国际化的消息占位符原文**：

```
HTTP/2 200 | content-type: application/json | content-length: 74
{"code":-1,"msg":"{javax.validation.constraints.Max.message}","data":null}
```

即把 Bean Validation 框架（`javax.validation.constraints.Max`）、参数约束类型与**精确阈值 1500**
直接暴露给匿名调用方。属框架/参数指纹泄露 + 错误处理不规范（未兜底、未国际化），
**未取得任何数据、未绕过鉴权** → low。

价值在于：给后续参数构造提供了精确边界（打 1500 附近取最大样本）、可当作同构建层/同构服务的指纹。

## 前置条件

| 项 | 要求 |
|---|---|
| 层 | ShieldEdges 后的 **origin 旧构建**：`23.145.196.2/3/4/131/132/133`、`23.147.76.131/132/133`。ESA 边缘 `47.237.193.252` 是裁剪后的新构建，可能不表现该回显 |
| 出口 | **必须是住宅/ISP 型 ASN**（平台代理池住宅节点）。CN 云主机与机房 ASN 被按源 IP 信誉丢弃，表现为全端口超时 |
| 凭据 | 无需任何 Cookie / Authorization / token / 签名头 |
| 方法 | 只读 GET；串行间隔 ≥2s 避免边缘频控 |

> 该 origin 层与 KB#579（market reminder settings 零鉴权 IDOR）是**同一批旧构建副本**，
> 可用 `/futures/fapi/market/v3/api-docs` 做层指纹：origin 200/约 66KB/48 paths，
> 边缘 44 paths。同层 `x-ratelimit-remaining: 9999`。

## 复现

```bash
IP=23.145.196.2
U='https://aeget.com/futures/fapi/market/v1/public/q/kline/cache'

# 1) 基线：合法区间内的 limit 通过 @Max 校验，进入 symbol 校验分支
curl -skG --noproxy '*' --resolve aeget.com:443:$IP "$U" \
  --data-urlencode symbol=BTC-USDT -d interval=1m -d limit=100
# 200 / 46B / {"code":-1,"msg":"invalid symbol","data":null}

# 2) 边界值 1500（仍走正常分支）
curl -skG --noproxy '*' --resolve aeget.com:443:$IP "$U" \
  --data-urlencode symbol=BTC_USDT -d interval=1m -d limit=1500
# 200 / 46B / {"code":-1,"msg":"invalid symbol","data":null}

# 3) 越界 1501：命中 @Max，回显消息键
curl -skG --noproxy '*' --resolve aeget.com:443:$IP "$U" \
  --data-urlencode symbol=BTC_USDT -d interval=1m -d limit=1501
# 200 / 74B / {"code":-1,"msg":"{javax.validation.constraints.Max.message}","data":null}

# 4) 复现性：换大值应为同一 74B 包体
curl -skG --noproxy '*' --resolve aeget.com:443:$IP "$U" \
  --data-urlencode symbol=BTC-USDT -d interval=1m -d limit=2000
# 200 / 74B，与 1501 逐字节同 sha（49a51af8…）
```

## 判据矩阵

| limit | 响应 | 说明 |
|---|---|---|
| 100（BTC-USDT） | 200 / 46B `{"code":-1,"msg":"invalid symbol"}` | 通过校验，落到 symbol 分支 |
| 1500 | 200 / 46B `invalid symbol` | 阈值边界，仍正常 |
| **1501** | **200 / 74B `{javax.validation.constraints.Max.message}`** | 命中 @Max，消息键未解析 |
| 2000 | 200 / 74B，同 sha | 跨值/跨出口稳定 |
| 0 | 200 / 45B `{"code":-1,"msg":"invalid limit"}` | 下界分支 |
| `abc` / `1e309` | 200 / 45B `{"code":-1,"msg":"invalid param"}` | 类型解析失败分支 |

**成立要点**：1500 与 1501 响应体不同（46B vs 74B），且 1501 与 2000 逐字节相同
⇒ 回显由输入值确定，是确定分支，不是偶发错误页或固定兜底页。
`data` 恒为 `null` ⇒ 没有业务数据回显。

## 影响与边界

- 泄露：Spring/Bean Validation 技术栈、`@Max` 约束存在性、精确阈值 1500、全局异常处理未国际化未兜底
- 用途：确认同构建层、给分页/区间类参数摸边界、评估错误处理规范性
- **不成立的部分（已证否，别过度上报）**：无数据回显（`data:null`）、无鉴权绕过、无注入、
  无法提升权限或作为横向入口；不要据此报 medium 以上

## 失败常见原因

1. **打错层**：直接打 ESA 边缘 `47.237.193.252` → 无此回显。必须先按 `/v3/api-docs`（48 vs 44 paths）确认是 origin 旧构建。
2. **出口 ASN 不对**：云主机/机房 IP → 全端口超时，容易误判"接口没了"。换住宅节点，用 `-w '%{remote_ip}'` 或 `-v` 核对对端。
3. **`--resolve` 未生效**：本地/平台 HTTP 代理会按 Host 自行解析并把 CONNECT 送到别处 —— 必须 `--noproxy '*'`。
4. **参数名猜错**：本接口契约是 `symbol` / `interval` / `limit`，不是 `pageNo` / `pageSize`；按 api-docs 走。
5. **只看一个越界值**：必须做 1500/1501 相邻对照，否则无法排除"任意非法输入都返回同一错误"的假阳性。

## 收尾

全程只读 GET，无写入，无需清理。建议顺手保存 `/futures/fapi/market/v3/api-docs`
（200 / 约 66360B / 48 paths）作为构建指纹留档。
