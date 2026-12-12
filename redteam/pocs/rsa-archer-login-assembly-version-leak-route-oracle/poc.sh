# RSA Archer REST 登录接口版本泄露 + 路由枚举 oracle

## 指纹
- REST 基路径 `/api/core/...`，ASP.NET Web API（错误体为 `{"Message":...,"MessageDetail":...}`）
- 登录接口 `POST /api/core/security/login`，body 字段 `Username` / `Password` / `InstanceName`
- 多实例部署时 `InstanceName` 为实例标识（如 `PRO`）

## 1. 匿名取精确程序集版本（核心）

```bash
HOST=archer.example.com

curl -sS -k -i "https://$HOST/api/core/security/login" \
  -H 'Content-Type: application/json' \
  -d '{"Username":"zz_archer_probe","Password":"zz_invalid_pw_9931","InstanceName":"PRO"}'
```

实测响应（HTTP/2 200，443B）：

```json
{
  "Links": [],
  "RequestedObject": null,
  "IsSuccessful": false,
  "ValidationMessages": [
    {
      "Reason": "Validation",
      "Severity": 3,
      "MessageKey": "ValidationMessageTemplates:LoginNotValid",
      "Description": "ValidationMessageTemplates:CredentialValidationError",
      "Validator": "ArcherApi.Controllers.SecurityController, ArcherApi, Version=6.15.1001.10164, Culture=neutral, PublicKeyToken=null"
    }
  ]
}
```

判据：
- HTTP 200（不是 401），`IsSuccessful=false`；
- `ValidationMessages[].Validator` 里含 `ArcherApi, Version=<x.y.z.build>` —— 这是服务端程序集完整名，不是猜测值；
- 能返回 CredentialValidationError 说明该实例走**本地凭据校验**，而非 SSO-only。

提取版本：

```bash
curl -sS -k "https://$HOST/api/core/security/login" \
  -H 'Content-Type: application/json' \
  -d '{"Username":"zz_probe","Password":"x"}' \
| python3 -c "import sys,re;t=sys.stdin.read();m=re.search(r'ArcherApi, Version=([0-9.]+)',t);print(m.group(1) if m else 'no-version')"
```

## 2. 未授权路由枚举 oracle

```bash
# 未知 controller
curl -sS -k -i "https://$HOST/api/core/zzz_bogus_9931"
```

实测：

```json
HTTP/2 404
{"Message":"No HTTP resource was found that matches the request URI 'https://.../api/core/zzz_bogus_9931'.",
 "MessageDetail":"No type was found that matches the controller named 'zzz_bogus_9931'."}
```

判据：
- `No type was found that matches the controller named '<x>'` → 该 controller **不存在**；
- 若 controller 存在但 action 不存在，MessageDetail 文案会变为“找不到 action/方法”一类 → controller **存在**。

因此即使没有 OpenAPI 文档，也能通过 404 文案二分，枚举 `/api/core/` 下的 controller 是否存在（只读、无副作用）。

## 3. 版本→nday 的正确用法

1. 记录精确版本，例如 `6.15.1001.10164`（`6.15.<build>` 对应 6.15 分支的某个补丁级）。
2. 检索 RSA Archer 6.15 的安全公告/补丁说明与 Archer 依赖的 Telerik UI 组件版本漏洞。
3. 对每个候选 nday 做**只读可达性验证**（例如某接口是否存在、是否回显特征），再判断是否可进一步利用。
4. 不要仅凭版本号就报告“存在 RCE”。

## 4. 失败与误报排查

| 现象 | 含义 / 处理 |
|---|---|
| 404 且非 JSON | REST 未暴露或路径前缀不同（试 http/1.1、`/RSAArcher/` 前缀、去掉端口 443 的前置网关） |
| 302 / 跳转 SSO | 站点 SSO-only，本地凭据校验关闭，版本回显可能不出现 |
| 403 / 502 | 前置 WAF 拦 POST；换浏览器 UA、降低频率、必要时走受管代理 |
| Validator 被裁剪空 | 试空 `Username`、错误 `InstanceName`、缺字段，触发其他校验分支 |
| 频繁探测后 429/锁定 | 该接口有频控/锁定（本条未验证阈值）；单次取证即可，勿做口令喷洒 |

## 5. 影响与定性

- 类别：信息泄露（版本指纹），严重度 low。
- 价值：把后续 nday 检索从“盲猜版本”变成精确版本匹配；同时确认登录接口对匿名者响应统一 200 JSON（单次会话未观察到锁定/频控迹象，但未验证阈值）。
- 边界：不要写成“未授权登录”或“存在 RCE”；本条只证明版本回显与路由 oracle。