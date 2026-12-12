# Devise 重置口令控制器：HTML 分支吞掉 reset_password_token 校验错误，JSON 分支 422 显式拒绝

## 一句话
同一个 Devise 密码重置控制器（`PUT /api/users/password`，即 `PasswordsController#update`）在 `respond_to` 的 HTML / JSON 两个分支上，对「无效 `reset_password_token`」给出完全不同可见度的结果：HTML 分支恒 `200` 静默重渲染（flash 空、无任何错误节点），JSON 分支 `422 {"errors":{"reset_password_token":["is invalid"]}}`。HTML 通道因此不构成 token 有效性 oracle；反过来，任何依赖 HTML 回显判断「token 是否有效 / 改密是否成功」的自动化都会被静默失败误导。

## 适用面 / 前置条件
- Rails + Devise（`devise` 的 `PasswordsController`），路由形如 `PUT /api/users/password`；同路径 `POST` = 发送重置邮件（create），`PUT` = 用 token 改密（update）。
- 控制器使用 `respond_to do |format| format.html ... format.json ... end`，JSON 分支走 `render json: { errors: resource.errors }, status: :unprocessable_entity`。
- 无需账号、无需有效 reset token、无需邮箱可达。
- 需要**同一个 cookie jar**：先匿名拿到会话 Cookie（形如 `_<app>_session`，本例 `_casino_session`，32 位 hex）与页面里的 `authenticity_token`，后续请求复用。
- 建议 `curl --noproxy '*'` 直连；平台代理 / mitm 会改写响应或返回代理页，是本类判定最常见的假阴性来源。

## 复现步骤

### 0) 变量
```bash
H='https://<API_HOST>'
U="$H/api/users/password"
J=/tmp/jar.txt; rm -f $J
```

### 1) 匿名 CSRF 供给点：空 PUT 拿重置表单
```bash
curl -sS --noproxy '*' -m 25 -D h1.hdr -o b1.body \
  -X PUT "$U" \
  -H 'Accept: text/html' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-binary '' -c $J -b $J \
  -w 'code=%{http_code} size=%{size_download}\n'

grep -oE '<meta name="csrf-token" content="[^"]+"' b1.body
grep -oE '<input type="hidden" name="authenticity_token" value="[^"]+"' b1.body
grep -oE '<h2>[^<]+</h2>|action="[^"]+"|name="_method" value="[^"]+"' b1.body
```
期望：`200`，body ≈3.1KB，含 `<h2>Change your password</h2>`、`action="/users/password"`、hidden `_method=put`、hidden `user[reset_password_token]`；并且**同时存在** `<meta name="csrf-token">` 与表单 `authenticity_token`（本例 86 字符）。响应 `Set-Cookie` 下发一个新的匿名会话 Cookie。
> 这就是「匿名第二 CSRF 供给点」：未登录也能拿到一枚服务端认可的 authenticity_token。

### 2) HTML 分支：无效 reset_password_token 被静默吞掉
```bash
TOK=$(grep -oE '<input type="hidden" name="authenticity_token" value="[^"]+"' b1.body \
      | head -1 | sed 's/.*value="//;s/"//')

curl -sS --noproxy '*' -m 25 -D h2.hdr -o b2.body \
  -X POST "$U" \
  -H 'Accept: text/html' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  -c $J -b $J \
  --data-binary "_method=put&authenticity_token=${TOK}&user%5Breset_password_token%5D=Zz9xQ2mK7pL4vN8sT1wR&user%5Bpassword%5D=NewPw!2026zz&user%5Bpassword_confirmation%5D=NewPw!2026zz" \
  -w 'code=%{http_code} size=%{size_download}\n'

grep -iE '^(HTTP/|x-runtime|set-cookie: _)' h2.hdr
grep -o "<div id='flash-message'>[^<]*</div>" b2.body
for k in invalid error successfully changed expired blank; do
  printf '%-12s %s\n' "$k" "$(grep -ic "$k" b2.body)"
done
```

### 3) 强化判定：与基线做归一化 diff
```bash
norm() { sed 's/[a-zA-Z0-9+/=]\{40,\}/TOKEN/g' "$1"; }
diff <(norm b1.body) <(norm b2.body)
```
只剩三处差异：① 静态资源 query 时间戳；② 新签发的 csrf-token；③ 提交的 `user[reset_password_token]` 值被回填进 hidden input。**没有任何错误节点、没有 flash 内容** —— 失败被伪装成一次正常重渲染。

### 4) JSON 分支对照（同控制器、同无效 token）
```bash
curl -sS --noproxy '*' -m 25 -D h3.hdr -o b3.body \
  -X PUT "$U" \
  -H 'Accept: application/json' -H 'Content-Type: application/json' \
  -c $J -b $J \
  --data-binary '{"user":{"reset_password_token":"AAA","password":"NewPass123!"}}' \
  -w 'code=%{http_code} size=%{size_download}\n'
cat b3.body
```
期望 `422`，`{"errors":{"reset_password_token":["is invalid"]}}`（≈50B）。

### 5)（可选）闸门结构：create 动作有 Turnstile，update 动作不过闸
```bash
# 5a 纯 POST（=create/发信），不带 captcha
curl -sS --noproxy '*' -m 25 -X POST "$U" \
  -H 'Accept: application/json' -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-binary "authenticity_token=${TOK}&user%5Bemail%5D=a%40b.com" -w '\n%{http_code}\n'

# 5b 同上，但 captcha 放 query
curl -sS --noproxy '*' -m 30 -D h5.hdr -X POST "$U?user%5Bcaptcha%5D=qPosDummyTok" \
  -H 'Accept: application/json' -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-binary "authenticity_token=${TOK}&user%5Bemail%5D=a%40b.com" -w '\n%{http_code}\n'
grep -iE '^(HTTP|x-runtime)' h5.hdr
```
期望：5a `400 {"errors":{"captcha":"turnstile_token_missing"}}`，`x-runtime` ≈0.008s（早失败）；5b `400 {"errors":{"captcha":"turnstile_token_invalid"}}`，`x-runtime` ≈0.069s（真调 siteverify，慢约 9 倍）。
> 关键否证：登录口那套「`user[captcha]` 挪到 query 即跳过 siteverify」的参数位置分离**不适用于本控制器** —— query 侧 token 仍被送验。且 `PUT` / `_method=put` 的 update 动作本身不过 Turnstile，所以步骤 2 / 4 无需任何 captcha。

## 判据
1. **步骤 1**：HTML 分支 `200`，页面同时含 `<meta name="csrf-token">` + 表单 `authenticity_token` + hidden `_method=put` + `user[reset_password_token]` 输入框 → 匿名 CSRF 供给点成立。
2. **步骤 2**：无效 token 仍 `200`；`flash-message` 为空或不存在；`invalid|error|successfully|changed|expired|blank` 六个关键词计数全 0；无 `li.error`；`<h2>Change your password</h2>` 仍在；会话 Cookie 值不变（仍是匿名 32 位 hex，无登录态字段）。
3. **步骤 3**：归一化 diff 仅剩「资源时间戳 / 新 csrf-token / 回填的 token 值」三类差异，证明失败被伪装成正常重渲染。
4. **步骤 4**：JSON 分支同输入 `422` 且 `errors.reset_password_token = ["is invalid"]` → 后端确实校验、确实产出错误信息，HTML 分支只是不展示。2 与 4 同时成立才判定「格式分叉」成立。
5. **步骤 5**：missing 快 / invalid 慢 → 前者早失败、后者真调 siteverify；query 位置不绕过。

## 常见失败原因（假阴性 / 假阳性）
- **走代理或漏加 `--noproxy '*'`**：响应被改写、403/代理页、TLS 中断 → 误判「无此行为」。必须先拿到干净直连回显。
- **每次请求换 cookie jar / 不带 Cookie**：`authenticity_token` 属于匿名会话，跨会话提交会被拒（`422 InvalidAuthenticityToken` 或通用 422），看起来像「接口不存在」。
- **忘了 `Accept: text/html`**：请求落到 JSON 分支，看到 422 就以为「有报错、不存在静默问题」。必须显式带 `Accept: text/html`。
- **把 `200` 当「token 有效」或「改密成功」**：本形态下 200 恰恰是失败。判成功必须看会话是否变化、能否登录、Cookie 是否从匿名变已认证。
- **误把登录口的 query-param captcha 绕过套过来**：本控制器 query 侧 captcha 仍送验（见步骤 5），且 update 动作本身不过闸。
- **用绝对字节数硬比**：3.1KB / 3198B 是特定模板版本的产物，换构建就变。用「归一化 diff + 关键词计数」判，不要用 size 魔法值。
- **对同后端镜像 / 影子入口连打**：可能先命中限速（`429 Throttled. Please try later.`，`x-ratelimit-limit: 3`），把限速当业务错误。
- **响应出现 `turnstile_token_missing` 而本次用的是 `_method=put`**：说明路由没走 update（`_method` 丢失或被代理吞掉），检查 form-encoded 与 `_method=put` 是否确实到达。

## 影响与边界（低危，务必按此表述）
- 成立的是**信息可见性 / 交互一致性缺陷**：HTML 通道对无效 reset token 的失败完全不可见，用户与自动化都无法判断 token 是否失效、改密是否成功；同一后端在 JSON 通道却能给出明确 422。属低危信息暴露 / 可用性缺陷，**不是认证绕过**。
- 未取得任何身份：会话 Cookie 始终是匿名 32 位 hex（未登录），不是已认证会话。
- 未取得 reset token、未改任何口令、不宣称账号接管。
- 匿名 CSRF 供给点本身只是 Rails 对匿名会话的正常发 token；因会话无权限，不能据此主张越权 CSRF。
- 重开 / 升级条件：若某版本 HTML 分支开始渲染 `li.error` / flash，或 JSON 分支也开始恒 200，则本条目判据失效，需重新实测。

## 参考产物（形态值，仅供比对）
- 空 PUT HTML：`200` / 3169B（含 meta csrf-token + 表单 authenticity_token 86 字符）
- 无效 token HTML：`200` / 3198B，`x-runtime` 0.0139，flash 无匹配，关键词全 0
- 无效 token JSON：`422` / 50B，`{"errors":{"reset_password_token":["is invalid"]}}`
- captcha 缺失（create）：`400` / `turnstile_token_missing`，`x-runtime` 0.0072~0.0081
- captcha query 位置（create）：`400` / `turnstile_token_invalid`，`x-runtime` 0.0687
- 同后端镜像入口：`429 Throttled. Please try later.`，`x-ratelimit-limit: 3`