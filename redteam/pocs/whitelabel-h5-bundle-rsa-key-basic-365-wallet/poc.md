# 白标 H5 钱包 bundle 硬编码 RSA-1024 响应解密私钥 + OAuth2 Basic 凭据（365 Wallet 实例）

## 结论

365 Wallet H5 主 bundle（无需登录即可下载）明文内嵌：

- `API_PRIVATE_KEY`：RSA-1024 响应解密私钥（PKCS8，`MIIC...` 开头），`openssl rsa -check` 有效；
- `API_PUBLIC_KEY`：请求 AES 密钥的封装公钥（`MIGf...` 开头）；
- `BASIC_TOKEN`：base64 的 OAuth2 `client_id:client_secret`（本文脱敏为 `<REDACTED>`）。

任何人对该 App 的 API 流量都能离线解密，并可用该 Basic 复刻客户端信封调用网关。
这与 CBPay（kb#39486）/HDPay（kb#39485）是**同一族白标框架的同一泄露模式**；
但私钥与 client 凭据每个品牌独立生成，必须逐站现取，不能跨站套用。

## 前置

- 公网可访问 H5 站（常挂 Cloudflare），零账号 / 零 Cookie / 零 Token。
- `openssl`、`python3`（需要时配 `pycryptodome`）。
- 本机有 TUN/全局代理时 `curl --noproxy '*'`，避免代理拦截页造成假 200。

## 步骤

### 1) 取主 bundle

```bash
curl -sS --noproxy '*' -H 'User-Agent: Mozilla/5.0' \
  'https://<HOST>/static/js/index-<hash>.js' -o index.js
```

判据：`200` + `application/javascript`（本实例约 984KB）。
bundle 名/hash 随构建变，务必从 `/index.html` 或 `/pc.html` 的 `<script src>` 现取。

### 2) 提取常量

```bash
grep -oE 'API_PRIVATE_KEY|API_PUBLIC_KEY|BASIC_TOKEN|MIIC[A-Za-z0-9+/=]{300,}' index.js
# BASIC_TOKEN 为 base64；解码：
#   echo '<BASIC_TOKEN>' | base64 -d   →  client_id:client_secret
```

### 3) 校验私钥格式

```bash
echo '<API_PRIVATE_KEY>' | base64 -d > priv.der
openssl rsa -inform DER -in priv.der -check -noout
```

判据：`RSA key ok` / `Private-Key: (1024 bit, 2 primes)`。
仅有字符串常量而无调用点不算——要确认 bundle 里确实用它构造响应解密器。

### 4) 使用（离线解密 / 复刻信封）

同族协议（详见 kb#39486）：

- 外层请求恒为 `POST /api/<uuid>`，`Content-Type: application/json`；
- 请求体 `base64( AES-ECB-PKCS7( JSON{method,path,data,timestamp,uid,platform,token,reqid,...} ) )`；
- `encrypt-key: base64( RSA_PKCS1v15(API_PUBLIC_KEY, base64(AES密钥)) )`；
- 响应为 base64 后按 128 字节分段的 RSA-1024 密文，用 `API_PRIVATE_KEY` 逐段 PKCS1v15 解密、拼接、urldecode。

## 判据

- 私钥可被标准库导入，且与 bundle 内加密器成对 ⇒「API 加密不构成机密性控制」成立。
- **本实例只做了离线校验**：`openssl rsa -check` → ok（1024 bit）；网关在线
  `GET /api/auth/captcha2Base64?key=test123` → `403 {"code":500,"message":"H5非法请求"}`。
  未做线上解密验活。要升级结论，需按上述信封发一条只读请求并成功解出业务 JSON。

## 失败原因

| 现象 | 原因/对策 |
|---|---|
| bundle 404 / 返回 HTML | hash 过期或打到 SPA 兜底；回入口页重取 `<script src>` |
| 私钥导入失败 | 取到的是公钥（`MFww`/`MIGf` 开头）或 base64 断行；先 `base64 -d` |
| 解出乱码 | 少 urldecode；或 AES 模式/填充不对（同族为 ECB+PKCS7） |
| 跨站套用密钥失败 | 每品牌独立生成，必须从目标本站 bundle 现取 |
| 直接打业务接口回 403「H5非法请求」 | 未带信封；加密层是唯一门禁，而复刻它的材料都在 bundle 里 |

## 边界

- 只做静态/离线分析时，不得在报告里写成「已解密线上流量」。
- 后续若用该 Basic 做 password grant 枚举/写操作，需单独授权并遵守 RoE。