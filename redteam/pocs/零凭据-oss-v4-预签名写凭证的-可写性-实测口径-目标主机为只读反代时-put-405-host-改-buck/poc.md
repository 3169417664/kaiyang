# 预签名「签发」≠「可用」：把可写性判据补上

## 场景
零凭据拿到阿里云 OSS v4 预签名写 URL（`x-oss-credential=<AKID>/<date>/<region>/oss/aliyun_v4_request&x-oss-expires=3600&x-oss-signature-version=OSS4-HMAC-SHA256`）后，想知道"到底能不能写"。别假设能写。

## 三种 PUT 通道的实测结果（146.103.79.17 / siteCode 1386，2026-11-12）
| 通道 | 结果 |
|---|---|
| `PUT https://<target-ip><signed_path>` + `Host: <业务域>` （443） | **405 Not Allowed / 154B openresty** |
| 同上走 `:11688` | **405 Not Allowed / 154B openresty** |
| `PUT https://<target-ip><signed_path>` + `Host: <bucket>.oss-accelerate.aliyuncs.com` | **ConnectionResetError(104, 'Connection reset by peer')** |

⇒ 目标站点的 nginx/openresty 对 OSS 只做**只读反代**（GET 通、PUT 不转发）；把 Host 换成 bucket 域会被直接 RST（SNI/Host 与边缘不匹配）。

## 正确做法
1. 先判「签发」是否成立（200 + `X-Env-Go-Biz-Finance-Center: 0` + 解密 `code:1` + path 带 v4 签名参数）——这一步在授权目标内即可完成。
2. 判「可写」必须去**对象存储自己的端点**（`<bucket>.oss-accelerate.aliyuncs.com` 或解析后的 `*.oss-acc.aliyuncs.com`）发 PUT。**这一步会离开授权目标**：先确认该 bucket 域已进入任务范围（`add_task_scope` 需要任务上下文，独立会话里调用会报「需要任务上下文」而失败），否则按红线止步于签发判读，并在报告里明确写"凭证可用性未验证"而不是"已可写"。
3. 报告里区分三档，别混：
   - 签发出去了（凭证真实、含 AKID/region/3600s）
   - 凭证可写（PUT 200 且 ETag = 内容 MD5）
   - 经目标主机可写（一般**不成立**，只读反代）

## 判读坑
- 405 的 154B 页是 openresty 默认页（`<hr><center>openresty</center>`），带 `via: 1.1 PS-...` 边缘头 —— 说明请求到了边缘 nginx 就没往后走，不是 OSS 拒绝签名。
- Host 改成 bucket 域时的 `ConnectionResetError(104)` 是 TLS SNI 与实际连接目标不匹配造成的，**不能**当"bucket 不存在"或"凭证无效"的证据。
- 签发响应里 `x-oss-object-acl: private` + `x-oss-forbid-overwrite: true` 意味着即使写成功也只是新增一个私有对象、不能覆盖他人对象，这既限制了危害也限制了验证方式（不能用覆盖来证明写入）。