## 适用条件
- 目标前端为 webpack 打包（chunk 名带 hash），API 走统一网关且需 X-KK-* 签名头。
- WAF 为 Nginx/Lua 自定义，仅对字面 `/api/` 前缀做白名单。

## 判据 / 回显分叉
| 请求 | 回显 | 含义 |
|---|---|---|
| `/api/xxx`（正斜杠） | `404 562B <center>WAF</center>` | WAF 拦截 |
| `/api\xxx`（反斜杠）+ 只带 X-KK-* | `{"code":10108,"msg":"Failed to verify signature"}` | 到了网关，缺组件头 |
| 上述 + 完整 TB-* 头 + 正确签名 | `{"code":0,...}` | 通过（未授权） |
| 后台类接口（upload/memberfile/dictData） | `{"code":10901,"msg":"Background management login information is invalid"}` | 需后台登录态，未授权通道到此为止 |
| 业务前台接口（memberInfo 等） | `{"code":10004,"msg":"Login failed, please login again"}` | 需会员态 |

## 关键细节（踩过的坑）
- curl 不加 `--path-as-is` 会被规范化后打回 WAF。
- 签名不带时间窗、nonce 不去重 → 可无限重放，不需要"新鲜"时间戳。
- 缺 TB-SITE-ID 时偶发 10108，**别误判为密钥轮换**。
- 组件接口真实参数多用下划线：`dict_code`；传驼峰 `dictCode` 因 unknown-field 返回 `10001 传参错误`（易被误读成"参数被忽略"）。
- 裸字符串/数组 JSON body 会触发 NPE `10001 服务端发生异常`（errorSn 有值）。
- 注入：含 `1=1`、`sleep(`、`and x=x` 的串会被网关直接 `400 Request rejected`（SQLi 签名）；`' and 1=1` 这类返回 `1000 Parameter error`；单引号 `payment_method'` 返回 `data:[]`（非报错）→ 无布尔/时间/报错差分，别在这上面耗。
- batch/query 未知 dictCode 返回空数组；空串 `""` 会被归一为 `payment_method`（不是通配/全量），同名条目是因为同一 dictCode 有多条。

## 利用价值排序（未授权读拿到什么最值钱）
1. 字典类：payment_method / bank_code / usdtmerchant_bank_code / withdraw_type / finance_withdraw_status → 支付通道与提款状态机。
2. risk_control_tag（常带处置语义，如"提款挂起/提款免流水/白名单/不享受返水"）→ 直接等价于内部风控规则说明书。
3. tripartite_group / speed_group / manual_withdrawal 等上下分分组编号 + 对应 up/down 方向 → 后续写类接口伪造取值的关键字典。
4. static_source_file_path → 暴露总控后台/站点后台/财务中台三端分区（control/s-pro、site/s-pro、finance/s-pro）。
5. queryBannerList 的 createdBy/updatedBy → 后台操作账号池，配合登录口的账号存在性预言机做定向口令测试（注意 22064 账号锁，低速率）。

## 从"读"往"写/权限"推进的下一步
- 用真实后台账号池 + 免验证码登录端点（本例 /api/site/group/account/lg/v4、v5/login）做低速率口令测试拿 TB-TOKEN，再回头打 upload（memberfile/staticSource/v2/uploadFile）与 memberBanksInfo IDOR。
- 把所有 /component/** 端点再枚举一遍不同模块×版本组合，观察是否有返回非 10901 的路由（本例 1647 条里只有 dict/memberfile/file 命中且均 10901）。