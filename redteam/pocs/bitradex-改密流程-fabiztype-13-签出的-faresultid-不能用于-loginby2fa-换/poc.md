# 负面情报：biz13 faResultId 不能换登录 token

## 判据
| 输入 | 回显 | 含义 |
|---|---|---|
| `GET /v1/uaa/authorize/loginBy2Fa/<biz13 新铸 faResultId>` | `{"code":1312,"msg":"当前操作凭证无法操作当前流程"}` | 凭证存在但与当前流程(biz)不匹配 |
| `GET /v1/uaa/authorize/loginBy2Fa/00000000000000000000000000000000` | `{"code":1302,...}` | 不存在/已过期 |
| `GET /v1/uaa/authorize/loginBy2Fa/ffffffffffffffffffffffffffffffff`、`/zzzz` | `{"code":1302,...}` | 同上 |

结论：`faResultId` 不是通用的一次性通行证，服务端按 `faBizType` 校验；**改密流程（13）的 fid 不能当登录 fid 用**。

## 复现要点
1. GT4 换证：`POST /v1/app/public/captcha/validate?data=<snake_case json>&type=2` → `certificate=<hex>|2`。
2. `GET /v1/user/fa/getFaCheckItem?faBizType=13&puzzleValidateString=<cert>&userName=<email>` → `code:0` + `faCheckId`（faItems 里 `msgType:"102"`, `validateItemType:0`）。
3. `POST /v1/user/msg/doSendCode?codeType=102` body `{"codeType":102,"msgType":2,"faCheckId":...}` → `code:0`。
4. 读邮箱 6 位码 → `GET /v1/user/fa/getFaResult?faBizType=13&faCheckId=...&emailCode=...` → `code:0` + **新 faResultId**。
5. 立刻 `GET /v1/uaa/authorize/loginBy2Fa/<新 faResultId>` → **1312**。

## 附带经验（GT4 harness）
- geetest 面板在**同一 chrome user-data-dir 反复重跑后**会出现「点击后 window/slice/btn 宽度全 0、无 success」的退化；换全新 `--user-data-dir` + 新端口即恢复（本轮 9490 挂、9495 新 profile 一次过）。
- 拖动选择器必须排除 `geetest_btn_click`（它同样含 `geetest_btn_` 前缀）。
- 一张 certificate 只对第一个 userName 签发成功，第二个起回 `104 请输入正确的图形验证码`（一证一号）。