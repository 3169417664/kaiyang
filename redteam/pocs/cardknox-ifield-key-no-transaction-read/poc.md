# Cardknox iField key：查询/报表命令面为空的负面结论

端点 `POST https://x1.cardknox.com/gateway`，表单体，`xKey=ifields_...`。

## 错误签名分档
| 回显 | 含义 |
|---|---|
| `xErrorCode=01226` + `Invalid xcommand: <cmd>` | 网关不认识该命令名，或该 key 类型不支持 |
| `xErrorCode=02004` + `Permission Denied <Cmd>` | 命令存在，但此 key 无权限 |
| HTTP 403 HTML | 被前置层拦（如 `report:transaction`），与命令权限无关 |

## 2026-11-11 对 CardCash iField key 实测
- `cc:lookup` → `Permission Denied CC_Lookup` 02004（唯一"识别但无权"的读取命令）
- `cc:verify` / `cc:avs` / `avsonly` / `cc:report` / `trans:query` / `trans:lookup` / `trans:get` / `trans:list` / `trans:report` / `report:query` / `report:list` / `report:batch` / `token:query` / `token:lookup` / `cc:detail` / `cc:history` / `x:query` / `x:list` → `Invalid xcommand` 01226
- `report:transaction` → HTTP 403 `<title>403 Forbidden</title>`
- 所有响应体只有 `xResult=E` + `xError/xErrorCode` + `xRefNum` + `xDate`，无 `xMaskedCardNumber`/`xToken`/交易列表/持卡人字段
- 唯一数据回显仍是 `cc:save`：带 `xToken` 时返回该 token（同 MID vault 内）的 `xMaskedCardNumber`；带 `xAmount` 报 01706 Amount Not Supported

## 结论
iField key 的数据读取能力 = 0；支付数据暴露面不成立。要读交易/报表需另找 gateway（非 iField）凭证或 Cardknox 商户后台凭据。旁线：`x1.cardknox.com` 上 `report:transaction` 的 403 说明除 /gateway 外存在独立受保护报表路由，未来有生产凭据时可回探。