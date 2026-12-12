## 结论（negative）
POST /hall/api/member/thirdPartyRegister 在零凭据（仅公开 guest staticToken，token 头不做类型校验）+ 合规 platformId + body 内 token/version:9 + 自造 passwd + 全 DTO 补齐后，恒落 **98B / code:1128「注册或登入参数缺失，请重新填写」**，零 code:1、零新 required 字段回显、零 userInfos/session_key/username 回吐。
→ 该写口的 validator 层已被「明文回显字段名」预言机彻底枚举到底；卡点在业务层的第三方绑定判定，需要**真实第三方 OAuth access_token**，黑盒自造无法通过。停止重测本路。

## DTO 完整契约（实测顺序，Go validator）
| 顺序 | 字段 | 类型 | 规则 |
|---|---|---|---|
| 1 | access_token | string | 自造 32hex 即可 |
| 2 | requester_type | int | 2 可用（值域语义见 KB#683 冲突说明，未定论） |
| 3 | platformId | string | **4~6 位，至少含 2 位英文或数字**（超长/不合规回 122B 带规则原文） |
| 4 | loginId | string | required（UUID 或任意串均通过） |
| 5 | platformType | **string** | 传 int 落 66B「参数异常」（json unmarshal 类型拒绝） |
| 6 | passwd / token / version(9) / time(秒) | — | 补齐 |

## 四档长度/码谱（用于同族站分档）
- 89B → `loginId is a required field`
- 94B → `platformType is a required field`
- 66B → `参数异常`（**类型层**，不是门封死，别误判）
- 98B → `code:1128`（**业务层**；历史上同名档出现过 128B，长度随 extra.prompt 变化，**判档请用 code+msg，不要只用长度**）

全部业务档均带 `X-Env-Go-Biz-Member-Center-V2: 0`；随机 action 为 404/9B 且无任何 x-env 头，可作阴性对照。

## 复用方式
```bash
# 通道：staticToken <- GET /hall/api/gohal/getSysInfo?siteCode=<sc>
# K1 = md5(token+md5(token))[2:18]; AES-128-CBC/ZeroPadding/IV=5421698523412578
# 头：x-data-mode:chipher, content-type:text/plain, siteCode/currency/language/platformType + 25 字段设备头 + token:<staticToken>
```
同族站若需要判断「该写口是否也是同一个 1128 墙」，1 发即可：按上表补齐 6 项，看是否 98B/1128。
若某站出现 **code:1 且 data 含 userInfos/session_key/username**，则说明该站第三方绑定配置不同、写口真的开到底——此时应立即停手落盘，回打 /hall/api/member/user/info 与 /hall/api/member/getFastLogin 判 account_type/platfromid 是否翻档（非试玩账号判据）。