# 后台 SPA bundle 泄露 133 条管理 API + 兑换码格式 oracle

## 前置条件

- 零账号 / 零 Cookie / 零 Token。
- `curl -sk --noproxy '*'` 直连；桌面 UA。
- 目标后台与主站可能不同域（本族：dexterbot.shop 主站，tibo.ink 后台），先从主站 HTML/JS 找后台域名，不要只打主站。

## 复现步骤

### 1) 定位后台入口

```bash
# 主站首页与 robots/sitemap 里找后台域名或路径
curl -sk --noproxy '*' https://dexterbot.shop/robots.txt
curl -sk --noproxy '*' https://dexterbot.shop/ -o idx.html
grep -oE 'https?://[a-zA-Z0-9.-]+' idx.html | sort -u
```

### 2) 取后台 SPA 与 bundle

```bash
B='https://tibo.ink'
curl -sk --noproxy '*' -D h.txt -o admin.html "$B/"
# 判据：200 + SPA 外壳（<div id="app"> 或 /assets/index.<hash>.js）
grep -oE '<script[^>]+src="[^"]+"' admin.html
curl -sk --noproxy '*' -o app.js "$B<BUNDLE>"
```

### 3) 枚举管理 API 面

```bash
grep -oE '"/[A-Za-z0-9_./{}$:-]+"' app.js | sort -u | tee routes.txt | wc -l
# 本实例约 133 条；按业务分组：订单/发卡/用户/代理/财务/兑换
```

### 4) 兑换码格式 oracle

对兑换码查询端点分别提交：
- 明显非法格式（长度/字符集不符）→ 格式错误分支；
- 格式合法但不存在的码 → 不存在分支；
- 自建真实码 → 成功分支。

判据：三态文案/错误码稳定可分 → 可先本地生成"格式合法"候选，再批量探测；若只区分"格式错/其他"两态，则仅能做格式校验绕过测试，不能枚举真实码。

## 常见失败原因

1. 只打主站，后台在另一个域名/端口 → 漏掉真正入口。
2. bundle 分包：路由在 `chunk-*.js` 里，只抓 index 会少一大半。
3. 把格式 oracle 当成"可枚举有效码"——格式合法 ≠ 存在 ≠ 可用，必须三态校准。
4. 走代理导致 JS 被改写或 000。

## 影响边界

坐实：后台构建产物零凭据可读 + 133 条管理 API 清单 + 兑换码格式判定。不坐实：管理接口可未授权调用、券码可枚举命中。