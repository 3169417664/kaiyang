# my.liyoc.com 登录面零服务端限速/锁定 + GPS 遥测可伪造 + 邮箱存在性文案

来源：task#238 / finding_id=3256（confirmed，medium）

## 1. 前置
- 零账号（用任务内自建/不存在账号做阴性基线），零 Cookie；
- `curl -sk --noproxy '*'` 直连（走代理会命中 CF 风控，把"边缘 403"误判成"服务端限速"）；
- 串行 ≥1.2s；同一 egress IP 内完成整组，避免换 IP 污染计数。

## 2. 三组复现

### 2.1 口令登录连错 8 发（锁定/限速判据）
```bash
for i in $(seq 1 8); do
  curl -sk --noproxy '*' -o "lg$i.html" -w "$i %{http_code} %{size_download} %{time_total}\n" \
    -X POST "https://my.liyoc.com/login" \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "username=probe<rand>@example.com" \
    --data-urlencode "password=Wrong!Passw0rd#$i"
  sleep 1.2
done
md5sum lg*.html | sort
```
判据：8 发全部 **同一状态码 / 同一响应体长度 / 同一 md5**，无 429、无验证码升级、无"尝试次数过多/账号锁定"文案 ⇒ 无服务端失败计数与锁定。**注意区分**：CF 边缘的 403/挑战页不算服务端限速（有就不是 200 同形）。

### 2.2 邮箱 OTP 端点连发 10 发
```bash
for i in $(seq 1 10); do
  curl -sk --noproxy '*' -o "otp$i.json" -w "$i %{http_code} %{size_download}\n" \
    -X POST "https://my.liyoc.com/mail/sign-in-fp-otp.php" \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "email=probe<rand>@example.com"
  sleep 1.2
done
```
判据：10 发同形（无 429/无冷却），且**每次都可能真实外发**（只用自有信箱，别打他人邮箱）。

### 2.3 GPS 安全遥测与用户枚举
- `security_telemetry` 相关字段（经纬度/精度/时间戳）由客户端提供，服务端未见一致性校验 ⇒ 可任意伪造，位置风控可绕过。
- 登录/找回入口对不存在邮箱回 `Email not found!`，对存在邮箱走下一步 ⇒ 零凭据邮箱存在性 oracle（与 2.1 连用可先枚举再爆破）。

## 3. 判据汇总
1. 8 发口令 + 10 发 OTP 全部同形且无任何退避/挑战 ⇒ 限速只在边缘，应用层无失败计数。
2. 响应体逐字节同 md5（不是"看起来一样"）——这是排除"其实有计数但文案相同"的唯一方法。
3. `Email not found!` 与 2.1 的无限尝试组合 ⇒ 枚举 + 口令验证通道成立。

## 4. 失败排查
| 现象 | 原因 |
|---|---|
| 第 3 发起 403 + CF 页 | 命中 Cloudflare 风控，不是服务端锁定；降速/换干净出口重来 |
| 状态码开始变化 / 出现 captcha 参数 | 该实例已加服务端限速，本条不成立 |
| 全部 302 到同一页 | 判据要看响应体 md5，不只看状态码 |
| OTP 端点 404 | 路径拼写变体，从登录页 JS 里取真实 action |

## 5. 影响与边界（如实）
- 成立：应用层无登录失败锁定/无速率限制（仅 CDN 边缘），口令与邮箱 OTP 两条通道都可被高频尝试；遥测可伪造；存在邮箱枚举文案。
- **不成立**：本轮**未取得任何账号登录成功**，也没有弱口令命中；因此这是"缺乏对抗措施"的确证，不是账号接管。不要写成"可爆破出账号"。
- 定级 medium：缺限速 + 枚举是前置条件，实际风险取决于口令强度。