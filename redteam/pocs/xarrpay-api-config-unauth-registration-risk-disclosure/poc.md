# 易支付网关（XArrPay 系）GET /api/config 零鉴权下发全站运行配置

## 1. 一句话

SPA 启动前预置的运行配置接口 `/api/config` 未做任何鉴权，直接返回 `window.__XArrConfig = {...}` 形式的全站配置 JSON：注册链全部约束、验证码规格、上传后缀白名单、支付/充值开关与**精确版本号**。零 Cookie、零 Token、零 Referer 即可读。

## 2. 前置条件

- 目标为 XArrPay / xarr-pay 系易支付网关（Vue 商户端 SPA，后端 `/api/*` JSON）
- 直连：`curl -sS -k --noproxy '*'`（走平台 mitm 代理该域常 TLS EOF / 响应改写，是最常见假阴性来源）
- 无需任何凭据（Cookie / Token / Referer 全不需要）
- 串行，只读 GET

## 3. 复现（一发判定）

```bash
H='https://<pay-host>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl -sS -k --noproxy '*' -A "$UA" -H 'Accept: */*' \
     -w '\n[http=%{http_code} size=%{size_download}B]\n' \
     "$H/api/config?_t=1" -o config.js
head -c 400 config.js
```

## 4. 判据

1. HTTP `200`，`content-type: application/javascript`（或 text/javascript）；
2. 正文以 `window.__XArrConfig = {` 开头，是合法 JSON 对象；
3. 对象里出现下列敏感键（不同版本键集有增删，命中 5 个以上即成立）：

| 键 | 含义 |
|---|---|
| `reg_enable` | 注册总开关（1=开） |
| `reg_need_qq` | 注册是否强制 QQ 号字段 |
| `reg_email_option` / `reg_phone_option` | 注册邮箱/手机号必填策略 |
| `reg_pay_enable` / `reg_pay_amount` | 注册是否收费、金额 |
| `reg_card_enable` | 卡密注册策略 |
| `captcha_email_code_num` / `captcha_email_code_type` | 邮箱验证码位数与字符集（如 6 / mixed） |
| `captcha_code_num` / `captcha_sms_code_num` | 图形码/短信码位数（如 4） |
| `user_verification_status` / `user_verification_must` | 实名/KYC 是否强制 |
| `system_upload_image_suffix` | 上传后缀白名单（如 jpg,jpeg,png,gif,bmp,webp） |
| `recommend_enable` / `recommend_reg_code_enabled` | 推广/推荐码策略 |
| `version` / `version_code` | 精确版本号（如 1.5.1.15 / 15115） |
| `open_id` | 站点唯一标识 |

实测样例（脱敏规模）：200 / 约 2.6KB，包含上表全部键。

## 5. 情报价值（怎么用）

- `version` + `version_code` → 精确 Nday 匹配（比 `/adminApi/System/config` 之类需绕门的接口更省事），可用 Docker Hub 同名镜像做私有构建对照；
- `reg_need_qq` / `reg_email_option` / `captcha_*_code_num` / `captcha_*_code_type` → 精确构造注册请求体，不必盲试字段名与验证码格式；
- `reg_pay_enable` / `reg_pay_amount` → 判断注册是否需要付费（免费则注册链可自建账号）；
- `user_verification_must` → 判断后续业务是否需要实名，决定能否走到资金面；
- `system_upload_image_suffix` → 上传面后缀策略的比对基线（配合 MIME/双后缀绕过判定）；
- `open_id` → 同族站点/多开实例的指纹关联。

## 6. 失败 / 误判常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 000 / TLS EOF / 502 | 走了代理；`--noproxy '*'` 直连 |
| 返回 HTML（SPA 首页） | 路径前缀不对（有的挂在 `/api/config`，有的在商户端前缀下）；先从前端 bundle 里 grep `__XArrConfig` 或 `api/config` 确认真实路径 |
| 200 但 body 只有 `var config = {}` 之类 | 非同一产品/版本；对照键名表判断 |
| 带 `_t` 时间戳才命中 | 前置/CDN 对无查询串的静态路径有缓存规则，保留 `?_t=` 更稳 |
| 返回 403/404 且与随机路径同字节 | 目标前置层已对该路径设访问控制，本条不适用 |

## 7. 影响与分级

- 仅配置泄露、无凭证泄露 → 定 low（信息类）。
- 但它是注册链自动化、Nday 匹配与上传面构造的"精确参数包"，对后续拿立足点的性价比很高；报告时应写明可用于降低自动化门槛，而不是夸大为"配置可写"。

## 8. 证伪条件

`/api/config` 返回 401/403，或返回体不含上述任何运营配置键（仅前端静态常量），则本条不成立。