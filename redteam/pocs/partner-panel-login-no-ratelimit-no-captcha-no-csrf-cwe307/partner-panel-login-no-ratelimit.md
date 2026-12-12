# 合作伙伴面板登录口无速率限制 / 无验证码 / 无 CSRF（CWE-307）

## 指纹
- 登录页 `GET /panel/login`（PHP），仅 `#clientid` / `#password` 两个输入，无 captcha/turnstile，页面 meta `csrf_token` 为空。
- 登录 `POST /panel/partnerLogin`（`application/x-www-form-urlencoded`）。
- 失败响应恒定：HTTP 200 / 58B / `{"status":0,"msg":"Kullanıcı Adı ya da Parola Hatalı"}`。

## 前置
- 目标可从外网访问；若同源站做了 CF Host 路由，可用 `SNI=<主站域名>` + `Host: <partner 子域>` 的方式访问。
- 无需任何凭据/Cookie/CSRF token。
- 需**已知 clientid**：本类接口通常无用户名枚举 oracle（不存在的 clientid 与 admin 返回完全同一文案）。

## 复现步骤
1) 基线（单次失败）：
```bash
curl -sS --noproxy '*' -i -X POST 'https://<HOST>/panel/partnerLogin' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  -d 'clientid=admin&password=zzProbe0001'
```

2) 连发 20 次（每次不同口令，可更换 PHPSESSID），观察是否出现 429 / 锁定 / 验证码升级 / 延时递增：
```bash
for i in $(seq 1 20); do
  curl -sS --noproxy '*' -o /dev/null -w "%{http_code} %{size_download} %{time_total}\n" \
    -X POST 'https://<HOST>/panel/partnerLogin' \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    -d "clientid=admin&password=zzProbe$(printf '%04d' $i)"
done
```

3) 前端核对：`GET /panel/login`，确认无 captcha 字段、meta csrf_token 为空。

4) 枚举对照（可选）：`clientid=<不存在名>` → 与 admin 响应逐字节一致 ⇒ 无枚举 oracle。

## 判据
- 20 次以上连续失败全部同一 HTTP 码/长度/文案，无 429、无锁定、无验证码升级，单请求耗时稳定（本例 1.07–2.68s）⇒ 可无限在线猜口令。
- 报告必须写「无速率限制导致可无限尝试」，不能写成「已进入后台」。本轮实测未命中任何弱口令。

## 失败 / 常见误判
- 前置 CF/WAF 直接拦裸请求（403/挑战页）→ 先确认响应体是业务 JSON（58B 固定文案）。
- 走本机代理造成响应改写 → `--noproxy '*'` 直连。
- 有些实例失败文案会区分「用户不存在 / 口令错」→ 那就是枚举 oracle，应另立条目。
- 若中途出现验证码或 429，说明有速率限制，本条证伪。