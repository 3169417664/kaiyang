# MoonEx 登录面双重缺陷：后台登录 20+ req/s 无任何频控；API 登录用「三态差分 + remainingAttempts」可枚举账号

实例：moonex.io 后台登录（CI3）+ https://api.moonex.io 登录接口
来源：task#234 / finding_id=3347（verified / confirmed / medium）

## 1. 缺陷 A：CI3 后台登录口零频控

- 3000 次连续登录尝试，实测 **20.53 req/s 持续无衰减**
- 全部返回 **HTTP 303**（重定向回登录页，CI3 失败语义）
- **0 次 429 / 0 次 403 / 0 次验证码 / 0 次账号锁定**
- 无 CAPTCHA、无 `Retry-After`、无递增延迟

⇒ 单 IP 每小时 ~7.2 万次口令尝试；分布式可线性放大。

## 2. 缺陷 B：API 登录三态差分 + remainingAttempts 第三 oracle

| 输入 | 状态码 / 体积 | 语义 |
|---|---|---|
| 不存在的账号 | `401` / 82B | 账号不存在（**先判账号，再判口令**） |
| 存在账号 + 错误口令（首次） | `400` / 116B | 口令错，响应含 `remainingAttempts` |
| 存在账号 + 错误口令（后续） | `401` / 104B | 计数递减后的形态，同样带 `remainingAttempts` |

三条判据：
1. **401/82B vs 400/116B** 的差分本身就是账号存在性 oracle（响应体与体积都不同，不需要计时）；
2. `remainingAttempts` 递减**只发生在「账号存在 + 口令错」分支** ⇒ 它是第三个、也是最强的 oracle：
   不存在的账号永远拿不到该字段/不会递减；
3. 账号锁定同样**只在该分支触发** ⇒ 「被锁」等于「账号存在」的又一层确认。

## 3. 复现

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# ① 缺陷 A：后台登录口压测（只统计状态码，不真爆破）
for i in $(seq 1 300); do
  curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' -A "$UA" \
    -X POST 'https://<admin-host>/admin/login' \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data "username=probe$i&password=Wrong!2026zz" >> codes.txt
done
sort codes.txt | uniq -c        # 期望清一色 303，无 429
# 用 time 统计 300 次总耗时 → 换算 req/s（本例 20.53 req/s，3000 次连续无衰减）

# ② 缺陷 B：三态差分（串行 ≥2s，避免互相污染计数）
curl -sk --noproxy '*' -A "$UA" -X POST 'https://api.<domain>/login' \
  -H 'Content-Type: application/json' \
  --data '{"username":"zz-no-such-user-<rand>","password":"Wrong!2026zz"}' \
  -D - -o a.json -w 'NONE %{http_code} %{size_download}\n'
curl -sk --noproxy '*' -A "$UA" -X POST 'https://api.<domain>/login' \
  -H 'Content-Type: application/json' \
  --data '{"username":"<known-existing>","password":"Wrong!2026zz"}' \
  -D - -o b.json -w 'EXIST %{http_code} %{size_download}\n'
cat b.json        # 期望含 remainingAttempts
```

## 4. 判据

1. 300 次连发，`uniq -c` 只有 303/400/401 一类，**无 429**、无验证码挑战；
2. 不存在账号 → 401/82B；存在账号 → 400/116B（或后续 401/104B）；
3. 存在账号的响应含 `remainingAttempts` 且逐次递减；
4. 锁定文案只在「存在账号 + 错口令」分支出现。

## 5. 失败/降级原因

| 现象 | 原因 |
|---|---|
| 出现 429 或验证码 | 目标已加频控（换口径，别硬爆） |
| 两种账号都回同一体 | 账号枚举已修复（统一文案/统一 dummy hash） |
| `remainingAttempts` 恒为定值 | 该字段是静态展示值，不是真实计数 |
| 000 / TLS EOF | 走了代理，加 `--noproxy '*'` |
| 请求被 WAF 拦成 403 页 | 降速 + 换 UA/出口；仍 403 说明有边缘规则 |

## 6. 影响

- 账号枚举（区分注册/未注册）+ 无频控 ⇒ 可对已确认账号做高速凭据填充；
- 枚举结果可直接喂给口令字典（配合 `remainingAttempts` 判断还剩多少次尝试空间，避免过早触发锁定）。

## 7. 修复

- 全站点统一登录失败文案与状态码（不要用 400/401 区分「账号不存在」与「口令错」）；
- 不在响应体暴露 `remainingAttempts`；
- 加 IP + 账号双维度频控、验证码与指数退避；锁定逻辑不要只挂在单一分支。