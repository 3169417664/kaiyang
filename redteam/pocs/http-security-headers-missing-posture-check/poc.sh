# HTTP 安全响应头缺失：判定法 + 正确分级口径

## 一、要查的四项与它们各自防什么
| 头 | 防什么 | 缺失后的真实后果 |
|---|---|---|
| `strict-transport-security` | 首次/后续明文降级、SSL stripping | 需配合「有 http 服务 / 有会话凭据」才有落点 |
| `content-security-policy` | XSS 执行面、资源注入 | 无 XSS 落点时价值有限；有 SRI 缺失/第三方脚本时价值上升 |
| `x-frame-options`（或 CSP frame-ancestors） | 点击劫持 | 需有「已登录态 + 有敏感操作按钮」才有落点 |
| `permissions-policy` | 摄像头/麦克风/定位等能力滥用 | 几乎无独立可利用面 |

**结论口径**：四项全缺、且站点无 Cookie / 无认证面 / http 强制跳 https / 内容全为公开静态，
就只能报「纵深防御缺口（security-misconfiguration，low）」，**不得**写成「可被点击劫持」「可被降级攻击」「可窃取会话」。

## 二、判定四步（缺一步结论就不硬）

### 1) 单路径基线
```bash
T='https://<target>'; UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl -sS --noproxy '*' -D - -o /dev/null "$T/login/" -H "User-Agent: $UA"
```
看实际返回了哪些头（常见会带 `x-content-type-options: nosniff`、`referrer-policy`、`access-control-allow-origin: *`），
顺手记下 `server:` 与 CDN 标识（Cloudflare / Cloudflare Pages / EdgeOne / Vercel），这决定「谁该配这个头」。

### 2) 多路径一致性（排除「单路径偶发」）
```bash
H_RE='^(strict-transport-security|content-security-policy|x-frame-options|permissions-policy):'
for p in / /login/ /sign-up/ /app/ /404 /nonexistent-xyz /payments/; do
  printf '%-18s ' "$p"
  curl -sS --noproxy '*' -D - -o /dev/null "$T$p" -H "User-Agent: $UA" | grep -icE "$H_RE"
done
```
- 全 0 ⇒ 全站一致缺失；
- 混有 1~4 ⇒ 只按「点」报，别扩大成「全站」。

### 3) 阳性质控（本类结论最容易死在测量误差上）
```bash
curl -sS --noproxy '*' -D - -o /dev/null https://www.cloudflare.com/ -H "User-Agent: $UA" | grep -iE "$H_RE"
```
同机、同 curl、同 UA 能读到 `strict-transport-security` / `content-security-policy` / `x-frame-options` / `permissions-policy`
⇒ 排除「本机/代理把安全头吃掉了」。**没有这一步的阴性结论不要落库。**

### 4) 可利用面收口（定级就靠这一步）
```bash
# a) http 是否强制跳 https
curl -sS --noproxy '*' -D - -o /dev/null "http://<target>/" -H "User-Agent: $UA" | head -5
# b) 是否有 Cookie 可被降级窃取（多路径计数）
for p in / /login/ /sign-up/ /app/ /robots.txt; do
  curl -sS --noproxy '*' -D h.txt -o /dev/null "$T$p" -H "User-Agent: $UA"; grep -ic '^set-cookie:' h.txt
done
# c) 是否真有表单/认证面（决定了 XFO 缺失有没有落点）
curl -sS --noproxy '*' "$T/login/" -H "User-Agent: $UA" | grep -icE '<form|type="password"'
# d) ACAO:* 是否真把敏感数据交出去了
curl -sS --noproxy '*' -D - -o /dev/null "$T/api/<任何一个真实业务读接口>" -H "User-Agent: $UA" -H 'Origin: https://evil.example'
```

## 三、判读树
```
四项全缺？
├─ 否 → 按缺失的项 + 该头防的攻击面分别定级
└─ 是
   ├─ 有 Set-Cookie + 有登录后敏感操作 → 可叠加点击劫持/降级风险，medium 起
   ├─ 有 XSS 落点但无 CSP → 与 XSS 合并计，单独记 low/medium
   └─ 全静态 / 无 Cookie / http 已 301 → 纵深防御缺口，low
```

## 四、失败/误判的常见原因
| 现象 | 原因 |
|---|---|
| 本机什么都读不到 | 走了 mitm 代理；改 `--noproxy '*'` / `requests trust_env=False` |
| 只有首页缺，其他页面有 | 静态站首页与动态页不同源/不同 CDN 规则；按点报 |
| 响应头里出现 `cf-cache-status: HIT` 且头缺失 | 打到缓存旧版本；加随机 query 或 `Cache-Control: no-cache` 重取 |
| 以为 ACAO:* 就是 CORS 漏洞 | 未校验响应体是否含敏感数据；先确认是否真把数据交给任意 Origin |
| 把「无 CSP」当 XSS | 无反射/存储型落点时，无 CSP 不构成独立漏洞 |

## 五、落库/报告模板
- 标题：`<站点> 全站缺失 HSTS / CSP / X-Frame-Options / Permissions-Policy（纵深防御缺口）`
- 证据三件套：① 单路径完整响应头；② 多路径 grep 计数全 0；③ 对照站点正常读到四项。
- 收口三件套：http→https 强制跳转回显；多路径 Set-Cookie 计数为 0；表单/认证面计数。
- 定级：low；并在正文显式写「非可直接利用漏洞」。