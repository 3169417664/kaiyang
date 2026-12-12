# 负面情报：CloudFront 路径规则变体穿透 ≠ 业务可达

## 背景

目标前置 CloudFront，行为规则按**原始路径**匹配 `/df-auth/*` 等前缀。理论绕过：改变大小写或插入双斜杠，使规则不命中而回源。

## 实测结论（已证否）

```bash
H='https://gw.apia3xjg.com'
# 基线：规范路径 → 规则命中（被处理/被拦）
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$H/df-auth/auth/login"
# 变体：大写 / 双斜杠 / 混合
curl -sk --noproxy '*' --path-as-is -o /dev/null -w '%{http_code} %{size_download}\n' "$H/DF-AUTH/auth/login"
curl -sk --noproxy '*' --path-as-is -o /dev/null -w '%{http_code} %{size_download}\n' "$H//df-auth/auth/login"
curl -sk --noproxy '*' --path-as-is -o /dev/null -w '%{http_code} %{size_download}\n' "$H/df-auth//auth/login"
```

结果：
- 变体确实绕过了 CDN 规则（响应头出现 `x-cache: Miss from cloudfront` / 直接回源特征，说明规则未命中）；
- 但回源后响应是**静态资源 404 兜底**（固定字节数、HTML/空体），不是登录 handler 的字段校验文案；
- 因此**没有**进入认证业务层，不构成鉴权绕过。

## 判据（什么才算成立）

必须同时满足：
1. 变体响应与规范路径响应在**业务层**可区分（否则只是回到同一个 CDN 缓存键）；
2. 变体回包出现 handler 特征：字段级校验文案、业务错误码、`Set-Cookie` 会话；
3. 用不存在路由做负控，排除"源站对任何路径都回同一兜底页"。

## 常见误判

- 看到 `x-cache: Miss` 就认为"绕过成功"——Miss 只说明没命中缓存，不代表命中业务。
- 把静态 404 的固定字节数当成"隐藏接口"。
- 没做 `--path-as-is`，curl 客户端把 `//` 归一化掉，实际没发出变体。

## 复用建议

同族目标若要复核，先跑上述三条变体 + 不存在路由负控；若仍只落静态兜底，直接判死，不要再花时间构造参数。