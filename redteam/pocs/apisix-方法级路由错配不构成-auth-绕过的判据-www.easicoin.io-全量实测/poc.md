## 结论
当网关（APISIX）按「精确路径+方法」挂 auth 插件时，**用相反方法打 private 路径确实会绕过 auth 插件被转发到 Spring**（响应是 0B HTTP404 且带应用自己的 Timenow/Traceid 头，而不是 91B {code:26200007,auth verify fail}）。但这**不等于鉴权绕过**：只有当 Spring 对那个方法也存在 handler 时才会返回业务数据。实测 253 条 private 动作（GET/POST 全交叉）+ 15 条代码中真实登记的 private 路径，反方法一律是 0B 后端 404，零业务层签名；PUT/PATCH/DELETE 同样 404。因此该机理由此证否。

## 判据
- `91B {"code":26200007,"message":"auth verify fail"}` = 已过 APISIX 路由且 auth 生效。
- `0B` + 响应头 `timenow`/`traceid` 的 HTTP 404 = 已转发到 Spring 且无该(路径,方法) handler → 无 auth 也无数据。
- 业务层签名（code 0 / 参数错误码 / 用户字段 / 26200000 上游错）= 真正的「路由漏挂 auth 且有 handler」，才算命中。
- **不要**把「反方法返回 404 而非 26200007」当成绕过。

## 坑：decrypt-before-auth 的 26200023
部分 private 路由把请求体 RSA 解密放在 auth 之前：未加密空体 POST 返回 `26200023 data decryption failed`（而不是 26200007），看着像 auth 被跳过。用目标真实公钥构造合法信封 `{"data": base64(RSA-OAEP-SHA256(json))}` 再打，即回到 26200007，证明 auth 仍生效。判型时务必先用合法信封复核一次，避免把 26200023 误报成绕过。

## 复用方式
1. 用五态基线校准（private GET→91B、同路径 POST→0B 带 Timenow、随机路径→0B）。
2. 对每个 private 路径发声明方法与反方法各一次；POST 只发空体。
3. 任何非 91B/非 0B 的响应先看 code；26200023/26200020 一律用合法信封复测。
4. 目标经平台记录代理出现 0B 无头（TLS EOF）时，用 `curl --noproxy '*'` 直连重测（本环境实测该目标直连稳定），否则会把代理断链误判成 404。