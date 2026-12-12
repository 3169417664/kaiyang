# TCG /wps 注册态判据校准（负面情报）

## 结论
`/wps/relay/<方法名>` 上返回 `400 / 128B / x-error-code: function.not.available (#543)` **不能**推出「该方法已注册但模块关闭」。

## 实测对照（https://www.88tvb.win，Merchant: 88tvbhkdf1）
| 请求 | 响应 | 归一化 |
|---|---|---|
| PUT /wps/relay/MCSFE_updateWhitelabel | 400/128B #543 | {"success":false,"errorCode":"function.not.available",...} |
| POST /wps/relay/MCSFE_updateWhitelabel | 400/128B #543 | 同上 |
| GET /wps/relay/MCSFE_updateWhitelabel | 400/128B #543 | 同上 |
| PUT /wps/relay/MCSFE_updateSystemSetting | 400/128B #543 | 同上 |
| PUT /wps/relay/MCSFE_saveSystemSetting | 400/128B #543 | 同上 |
| **PUT /wps/relay/MCSFE_zzNoSuchName9q（杜撰）** | 400/128B #543 | 同上，**逐字节同构** |
| **POST /wps/relay/zzNoSuchBareMethod9q（杜撰）** | 400/128B #543 | 同上，**逐字节同构** |

## 可用的注册判据（/wps/system/** 侧）
1. `#459 http_method_not_support`（500/111B）= **路径已注册，但该 HTTP 方法不支持** —— 可靠正向信号。
   例：`/wps/system/whitelabel` 的 OPTIONS 返回 `Allow: OPTIONS,HEAD,GET`，PUT/POST/PATCH 全为 #459 ⇒ 已注册且**只读**。
2. `#855 rest_not_found`（500/102B）= **未注册**。先对杜撰路径 `/wps/system/zzNoSuchSetting9q` 取基线（PUT/POST/PATCH 均 #855/102B），任何候选落 #855 即与杜撰基线同构 = 不存在。
3. `#543 function.not.available` 在 relay 层是前缀整体回退，**无注册语义**；要判 relay 方法是否存在需走裸 relay 路径看能否推进到 `#480 req_param_err` 之类更深错误码。

## 附带负面结论
`/wps/system/settings/consolidated` 的 PUT/POST 也为 #459（不可写）；对本文件的配置写面在公网侧封盘，285 键 whitelabelVal 真值无法经公网侧改写。