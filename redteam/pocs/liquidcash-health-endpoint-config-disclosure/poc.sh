# /health 零凭据泄露集成配置

## 请求
```
GET /health HTTP/1.1
Host: api.liquidcash.ng
```

## 响应（200，约 442B）
返回 JSON 里包含（脱敏示意）：
```json
{
  "status": "ok",
  "services": {
    "db": "up",
    "redis": "up",
    "payments": {"provider": "<PSP_NAME>", "mode": "live", "configured": true},
    "kyc": {"provider": "<KYC_VENDOR>", "enabled": true},
    "passkey": {"rpId": "<RP_ID>", "origin": "https://<FRONTEND_HOST>", "enabled": true}
  },
  "version": "<x.y.z>"
}
```

## 判据与价值
- 无 Authorization、无 Cookie，200 即成立；
- 泄露的是**资金通道 / KYC 供应商 / Passkey RP 配置**，可直接用于：
  - 判断生产是否 live 模式（决定是否值得继续打资金面）；
  - 拿到 WebAuthn 的 `rpId` 与 `origin`，据此构造 passkey 注册/登录的 origin 伪造测试；
  - 拿到第三方供应商名称，转去打其公开漏洞或供应链入口。
- 还可作为「服务健康 + DB/Redis 均可达」的可用性判断。

## 失败常见原因
- 网关把 `/health` 收敛到 404（仅内网可达）→ 试 `/api/health`、`/healthz`、`/v1/health`；
- 只返回 `{"status":"ok"}` → 说明做了裁剪，本条退化为纯存活探测；
- 走代理 → 000 假阴性，必须 `--noproxy '*'`。