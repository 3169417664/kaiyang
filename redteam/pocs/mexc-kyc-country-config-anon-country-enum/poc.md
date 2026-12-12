# MEXC /ucenter/api/kyc_country_config 匿名读取逐国 KYC 证件受理策略

## 一、前置条件

- 零账号、零 Cookie、零 Token、零签名；接口在 `/ucenter/api` 命名空间下但**被排除在 token 门之外**。
- `www.mexc.com` 对部分出口整站 Akamai 403（对 `www.mexc.co` 同后端镜像可达）。
- 裸 curl / python-requests 常被边缘 403；用 `curl_cffi` `impersonate="chrome131"` 或等价浏览器 TLS 指纹。
- 本机有记录代理时注意是否改写响应；建议 `curl --noproxy '*'` 或确认代理透传。
- 参数名不是猜的：来自 APK 反编译
  `com/mexc/client/mvp/model/api/service/UserService.java`
  → `@GET("/ucenter/api/kyc_country_config")` + `@Query("countryCode")`。

## 二、请求

```bash
# 基线：不带参数 —— 证明请求到达控制器（而不是被网关拦）
curl -sS --http2 'https://www.mexc.co/ucenter/api/kyc_country_config' \
  -H 'Accept: application/json'
# -> 200 {"success":false,"code":33333,"msg":"Parameter error"}

# 取某国策略（零鉴权）
curl -sS --http2 'https://www.mexc.co/ucenter/api/kyc_country_config?countryCode=US' \
  -H 'Accept: application/json'
```

实际回显（US）：

```json
{"success":true,"code":0,"data":{
  "idCards":[1,2,4,5,6,7],
  "passports":[1,4,7],
  "drivingLicenses":[1,2,4,5,6,7],
  "residencePermits":[1,2,4,5,6],
  "juniorCardTypes":[2],
  "seniorCardTypes":[2],
  "seniorSupportUpload":true,
  "supplementSupport":false,
  "seniorNonDoc":false,
  "supplementPopUp":false,
  "supplementSupportFileTypeSet":["JPG","PDF","PNG","JPEG"],
  "supplementRecommendFileTypeSet":[],
  "kycMode":2,
  "poiAuthorizePoaCardTypes":[0,1],
  "agreementRead":false
}}
```

## 三、判据

| 请求 | 期望 | 含义 |
|---|---|---|
| 无参 | 200 `code:33333 "Parameter error"` | 到达控制器（不是网关 401） |
| `countryCode=US` | 200 `success:true, code:0`, data 含 idCards/passports/... | **未授权读取成立** |
| `countryCode=CN` / `IR` | 200 code:0，但 idCards/passports 组合与 US 不同 | 配置按国家区分 |
| `countryCode=ZZ` | 200 `code:10053 "Country error"` | 国家存在性 oracle，可枚举支持国集合 |
| `/ucenter/api/zzz_random` | 401 空体 | 阴性对照：该命名空间确实有 token 门，本接口是白名单例外 |

## 四、字段语义（用于后续测试设计）

- `idCards / passports / drivingLicenses / residencePermits`：该国受理的证件类型**枚举 ID**（非明文名称，需配合前端 i18n 映射）。
- `juniorCardTypes / seniorCardTypes / seniorSupportUpload / seniorNonDoc`：未成年/多种卡类型与上传策略。
- `kycMode`：该国 KYC 流程模式（不同国家不同数值）。
- `supplementSupport / supplementSupportFileTypeSet`：补充材料开关与允许的扩展名。
- `poiAuthorizePoaCardTypes / agreementRead`：地址证明授权与协议展示开关。

**边界**：不含用户 PII、不含限额与审核阈值 —— 属策略配置类信息泄露，定级 low。
价值在于：拿到某国受理矩阵后，可直接推断后续 KYC 上传端点的参数契约（证件类型 ID、
允许的扩展名、是否需要补充材料），避免在业务面上盲试。

## 五、常见失败原因（假阴性）

1. **Akamai 403**：裸 curl / requests 打到 `www.mexc.com` 常见整站 403。换 `www.mexc.co` 镜像，或 curl_cffi `impersonate="chrome131"`。
2. **401 空体**：路径写错落到 `/ucenter/api` 的 token 门后面（该命名空间大部分路由需要 Ucenter-Token）。核对路径必须是 `kyc_country_config`。
3. **xxx 参数写成 `country` / `code` / `countryCode=us` 大小写**：参数名严格是 `countryCode`，值用大写 ISO-3166 alpha-2。
4. **只测 .com 就判定"接口下线"**：先跑 .co 镜像，同一后端。
5. **把 33333 当失败**：它是"到达控制器但缺参数"，是基线成立的证据，不是接口不可用。