# AWS Amplify 分支域名绕过 CloudFront WAF（同一后端，双域名不同防护）

来源：task#236 / finding_id=3280（confirmed，high；vuln_class=waf-validate control）
实例：受保护 `https://www.truoux.org`（CloudFront + WAF，403/919B）
旁路 `https://amplify-tru.d2jvsc1khlyana.amplifyapp.com`（Amplify 分支域，200 直达后端）

## 1. 原理
Amplify 托管的前端会给每个分支生成 `<branch>.<appid>.amplifyapp.com`，它经 Amplify 自己的 CloudFront 分发回源，**不经过主域那条带 WAF 的分发**。于是同一份后端 API：
- 主域 → WAF 规则命中 → 403 + 919B 拦截页（SQL/脚本/JNDI 关键字全被拦）
- 分支域 → 200 + 真实业务响应

## 2. 前置条件
- 主域确实挂 WAF（拿 403 + 固定字节数拦截页作基线）。
- 能拿到 Amplify 分支域名：前端 bundle 里 `window.__NUXT__.currentDomain`、`amplifyapp.com` 字符串、`<link rel=preconnect>`、CI 产物、证书 SAN、或 Google/FOFA 的 `site:amplifyapp.com <品牌>`。

## 3. 三步判据

### 3a 基线：主域被拦
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sk --noproxy '*' -A "$UA" -X POST "https://www.truoux.org/api/v1/upload/request" \
  -H 'Content-Type: application/json' -d '{"fileKey":"../../x"}' \
  -w '\nWAF %{http_code} %{size_download}\n' -o waf.html
# 期望：403 / 919B（CloudFront 拦截页）
```

### 3b 旁路：分支域同一 body 直达后端
```bash
curl -sk --noproxy '*' -A "$UA" -X POST "https://amplify-tru.d2jvsc1khlyana.amplifyapp.com/api/v1/upload/request" \
  -H 'Content-Type: application/json' -d '{"fileKey":"../../x"}' \
  -w '\nAMPLIFY %{http_code} %{size_download}\n' -o amp.json
# 实测：200 / 628B —— 业务层签名 URL 响应（不再是拦截页）
```

### 3c 关键字矩阵（证明 WAF 的规则面被整体绕过）
逐条同一 payload，只在两个域名之间切换：

| payload 类别 | 主域 | 分支域 |
|---|---|---|
| SQL 片段（`' OR 1=1--`） | 403 / 919B | 200（到达后端校验层） |
| `<script>alert(1)</script>` | 403 | 200 |
| `${jndi:ldap://...}` | 403 | 200 |
| `../../.env` | 403 | 200 |
| 普通业务参数（对照） | 200 | 200 |

判据：**同一 body，主域 403 / 分支域 200**，且分支域响应体是后端业务语义（不是 Amplify 的错页）。

## 4. 判据汇总
1. 主域对危险 payload 稳定 403 + 固定 919B（WAF 在位）；
2. 分支域同一 payload 200 且响应体为业务数据；
3. 普通参数两边都 200（排除"分支域本身挂了"）。

## 5. 失败时的常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 分支域也 403 | 该分支也挂了 WAF / 或你打的是 Amplify 的默认 404 |
| 分支域 404 / Amplify 错误页 | 分支名或 appId 错；从前端 bundle 里 grep `amplifyapp.com` 现取 |
| 分支域 200 但 body 是静态壳 | 该路径是前端路由不是 API；换真实 API 前缀（本例 `/api/v1/...`） |
| 两边都 200 | 主域 WAF 没覆盖该路径 → 你测不出差异，换危险 payload 再试 |
| 000 / 空 | 没加 `--noproxy '*'` |

## 6. 影响与边界（如实）
- 成立：CloudFront WAF 的**全部请求检查**（SQLi/XSS/JNDI/路径穿越关键字）可被分支域整体绕过，攻击面等于"WAF 不存在"。
- 边界：绕过 WAF 只是"到达后端"，**不等于**后端有漏洞；本例 `/api/v1/upload/request` 返回的是业务签名 URL（自身另有缺陷，但不属本条）。
- 防守收口：Amplify 分支域不应指向生产后端；给所有 `*.amplifyapp.com` 分支加同样 WAF/鉴权，或关闭预览分支的公网访问。