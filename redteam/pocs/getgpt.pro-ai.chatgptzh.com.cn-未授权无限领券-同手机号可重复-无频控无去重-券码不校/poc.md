# 未授权无限领券（同手机号可重复）

## 前置条件

- 零账号 / 零 Cookie；目标公网可达。
- `curl -sk --noproxy '*'` 直连；桌面 UA；`Content-Type: application/json`。
- 只用自己的测试手机号，不要打真实用户。

## 复现步骤

```bash
H='https://getgpt.pro'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36'

# 0) 从主站 bundle 定位领券接口与字段名（claim-coupon 族，路径随构建变化）
curl -sk --noproxy '*' -A "$UA" "$H/" -o idx.html
# grep script src → 下载主 chunk → grep -nE 'coupon|claim|receive|领'

# 1) 同一手机号连发 3 次
for i in 1 2 3; do
  curl -sk --noproxy '*' -X POST "$H<CLAIM_PATH>" \
    -H 'Content-Type: application/json' -A "$UA" \
    -d '{"phone":"<自己的测试号>"}' -w '\n[%{http_code} %{size_download}]\n'
done
```

判据：
- 三次均 200 且均返回**不同**券码 → 无幂等/无去重；
- 响应中无验证码要求、连续请求无 429 → 无频控；
- 记录三次返回的券码，进入下一步。

## 2) 下游有效性验证（决定定级）

把领到的券码提交到兑换/下单接口：
- 若可抵扣 → 升级为资金类缺陷，按 high/critical 重开；
- 若一律"无效/不存在" → 本缺陷只落在"产生脏券码记录"，定 low。

本实例为后者：券码不通过下游校验。

## 常见失败原因

1. 服务端按手机号做隐式去重但返回同一券码 → 看券码是否相同，别只看"领取成功"。
2. 前端有图形码但接口未校验 → 绕过的是前端而不是接口；直接打接口即可判定。
3. 边缘层 403（Cloudflare/Vercel 质询）→ 换出口或换同 deployment 默认域，别当接口结论。

## 影响边界

坐实：无限领取、无去重、无频控。不坐实：券码可用、可抵扣、可套现。