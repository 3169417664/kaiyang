# CF Managed Challenge 全站压制 —— 判定与复现手册（负面情报：被墙，非此路不通）

## 前置条件
- 无凭据、无 cf_clearance。
- 出口为数据中心 IP（本机直连或代理池 GW 系列节点）。
- 工具：curl 8.x、Playwright + Chrome（xvfb-run headful）。

## 复现步骤与判据

### 1. 确认盾类型（curl 直连）
```bash
curl -sk --noproxy '*' -o /dev/null -D - https://<目标域>/
curl -sk --noproxy '*' -o /dev/null -D - https://<目标域>/cocos/config_data.json
```
判据（成立）：
- HTTP 403，`server: cloudflare`
- 响应头 `cf-mitigated: challenge`
- 页面内 `cType = 'managed'`、`cvId = '3'`
- 标题「Just a moment…/请稍候…」，body ~5KB 盾页

### 2. UA 伪装验证（判否项）
```bash
curl -sk --noproxy '*' -A 'Googlebot/2.1 (+http://www.google.com/bot.html)' \
  -H 'X-Forwarded-For: 66.249.66.1' -o /dev/null -w '%{http_code}\n' https://<目标域>/
```
判据：仍 403 ⇒ Googlebot UA 对 CF managed challenge 无效（区别于同族 gocache WAF 的绕法，那条路在这里死）。

### 3. 真浏览器过盾尝试（Playwright + xvfb headful）
```python
# launch chromium 非 headless（xvfb-run 包裹），去 webdriver 痕迹，UA=Chrome/131
# goto https://<目标域>/，定位 challenges.cloudflare.com 的 turnstile iframe
# 实测 iframe box: x=192, y=280, w=300, h=65 → mouse.click(192+28, 280+32)
# 轮询 title，5s 间隔 × 24 轮
```
判据（失败特征）：60–120 秒后 title 恒为『请稍候…』不跳转 ⇒ 数据中心 IP 信誉导致 turnstile 交互式死循环。
产物参考：cfpass2.py / clickts.py / tryturn.py / turnstile.html / scr.png。

### 4. 旁路情报（全查一遍，均无新入口才算确认被墙）
- CT 日志：crt.sh + certspotter → 仅 `*.mm555.co` 泛证书
- DNS：apex 无 A 记录，仅本目标一条 A（指向 CF）
- rapiddns / OTX（OTX 常被限流，多试几次或换 key）
- 同族已知集群 IP/域 逐个 Host-probe（curl -H 'Host: <目标域>' http://<IP>/）→ 无一承载本站 vhost

## 失败时常见原因（对后人）
1. 出口 IP 是数据中心段 → turnstile 死循环是 IP 信誉问题，换 UA/指纹/点击坐标都救不了。
2. 以为 UA 伪装能过 → managed challenge 与 WAF 规则不同，Googlebot UA 只对部分 WAF 自定义规则有效。
3. 旁路只查了 CT → 泛证书场景 CT 无增量，必须叠加 DNS/rapiddns/Host-probe。
4. cf_clearance 过期或绑 IP/UA → 复用旧 clearance 时 IP、UA、TLS 指纹须与签发会话一致。

## 解锁路径（下一位接手者）
1. 住宅级/移动出口代理（住宅 IP 过 managed challenge 成功率高得多）。
2. 人工真浏览器过一次盾，导出 cf_clearance + user-agent，curl 带 cookie 直连。
3. 拿到 clearance 后第一目标：`/cocos/config_data.json` → 取 api_domain → 套 KB 零凭据弹药 #3669 / #3688 / #3657 / #3676。