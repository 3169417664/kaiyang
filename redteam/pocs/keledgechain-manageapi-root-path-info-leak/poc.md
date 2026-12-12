# 知传链 webportal .NET API（manageapi.keledgechain.com）根路径非预期系统信息/内部路径泄露

## 前置条件
- 无需任何认证、无需签名头、无需登录态。
- 其余路径受 X_Public_Nonce 签名门保护（缺该头返回 Code=14），只有根路径 `/` 跳过校验。

## 请求/命令
```bash
curl -sk --resolve manageapi.keledgechain.com:443:220.181.178.4 https://manageapi.keledgechain.com/
```

## 回显（证据）
HTTP 200，响应头 `server: Microsoft-IIS/10.0`、`x-powered-by: ASP.NET`
```json
{"Success":true,"Code":200,"Data":{"Message":"欢迎访问zclwebportal系统，您的IP：<IP>","Version":"0.1.21024.1","RelaseDate":"2023-02-13 10:52:15","StoreDirectory":"D:\\project\\digital_keledgechain\\webportal\\api\\wwwroot","IsUseStore":"455.90 G","IsAvilableStore":"44.10 G","TotalUseStore":"500.00 G"}}
```

## 判据
1. HTTP 200 + JSON Success=true，且 Data 内含：
   - StoreDirectory = 内部 Windows 磁盘绝对路径 `D:\project\digital_keledgechain\webportal\api\wwwroot`
   - Version / RelaseDate = 程序集版本与发布时间
   - IsUseStore / IsAvilableStore / TotalUseStore = 磁盘用量
2. 对照：`GET /swagger`、`/health`、`/status` 等其余路径返回
   `{"Success":false,"Code":14,"Description":"参数 X_Public_Nonce 不能为空"}`，
   证明只有根路径跳过签名门。

## 失败常见原因
- 目标非 IIS/.NET，或根路径被重写/拦截 → 无此 JSON 结构。
- 使用代理时 SNI/Host 解析被改写 → 用 `--resolve` 固定 origin，或加 `--noproxy '*'` 直连。
- origin IP 变更导致 443 不通 → 重新解析域名拿当前 A 记录替换 220.181.178.4。

## 发现/证据记录
- finding_id: 120；finding_checks.verdict=verified；findings.status=confirmed。
- provenance: 本机（Artex worker，2026-11-11，curl 直连目标 220.181.178.4:443，经平台记录代理）。
- entry_point: https://manageapi.keledgechain.com/ ；prerequisites: 无（无需认证、无需签名）。
- 泄露点：内部 Windows 部署路径 D:\project\digital_keledgechain\webportal\api\wwwroot、版本 0.1.21024.1、发布时间 2023-02-13、磁盘用量。