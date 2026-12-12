#!/usr/bin/env bash
# 前端 HTTP 封装把「完整请求体」console.log 出来 → 登录口令明文落到浏览器控制台
# 实例：交易所运营管理端 /adminka（Vite + Vue3 SPA；axios 实例封装 h8，导出别名 L）
# 前置：目标可达；零账号 / 零 Cookie / 零 token（漏洞本体在公开前端产物里，无需登录）
# 铁律：curl -sS -k --noproxy '*' 直连；走本机/平台 mitm 代理会改写 body 或恒返 502 → 假阴性
set -u

H="${H:-https://i.<主域>}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C="curl -sS -k --noproxy '*' -A $UA"
W=$(mktemp -d); cd "$W" || exit 1

# ---------- 1) 壳页：确认入口 + 现取 bundle 名 ----------
$C "$H/adminka" -o shell.html -w 'shell %{http_code} %{size_download}B\n'
grep -oE '/adminka/assets/[A-Za-z0-9_.-]+\.js' shell.html | sort -u > list.txt
cat list.txt
# 判据：200 且引用 /adminka/assets/index-<hash>.js；
#       通常两份：入口 390KB 级 + 主逻辑 660KB 级（别只下入口）

# ---------- 2) 线上副本一致性（证明分析的是线上真实代码，不是本地残留）----------
while read -r j; do
  $C -o "$(basename "$j")" -w "$j %{http_code} %{size_download}B\n" "$H$j"
done < list.txt
for f in ./*.js; do printf '%s %s\n' "$(wc -c <"$f")" "$f"; done
# 交叉核对：curl -sI 的 Content-Length 必须与本地 wc -c 相等

# ---------- 3) 主判据：封装函数首行把请求体 t 打日志 ----------
grep -ohE 'post\(e,t,r=\{"content-type":"application/json"\}\)\{return console\.log\(t\),[^}]{0,90}' ./*.js
# 命中样例：
#   post(e,t,r={"content-type":"application/json"}){return console.log(t),Xr.post(e,t,{headers:r})...
# 语义：post(路径, 请求体, 头) —— 先把 t（完整请求体）console.log 出去，再发请求

# ---------- 4) 别名链：确认登录走的正是这个封装（别看名字像就下结论）----------
grep -ohE 'export\{[^}]*h8 as L[^}]*\}' ./*.js            # 封装导出别名 → L
grep -ohE 'import\{[^}]*L as na[^}]*\}from"\./index-[A-Za-z0-9_-]+\.js"' ./*.js   # 入口再改名 → na
grep -ohE '[A-Za-z0-9_$]+\.post\("/auth/signIn"[^)]{0,90}' ./*.js
# 命中样例：const as=async(t,e)=>await na.post("/auth/signIn",{email:t,password:e});
# 结论链：h8 === L === na ⇒ signIn 的 {email,password} 必然进 console.log

# ---------- 5) 泄露面枚举：同一实例被全部写接口复用 ----------
grep -ohE '[A-Za-z0-9_$]+\.(post|put|patch|delete)\("/(user|withdrawals|auth)[^"]*"' ./*.js | sort -u
# 本次实例：/api/user/password {oldPassword,newPassword}
#           /api/user/verification/confirm {code}
#           /api/withdrawals/create

# ---------- 6) 浏览器侧确认（需要能接触目标浏览器控制台）----------
# 打开 $H/adminka → F12 Console → 登录框填任意 Email/Password → 提交
# 期望 Console 打印完整对象：
#   {email: "<输入的邮箱>", password: "<输入的明文口令>"}
# 说明：提交动作即触发点；不需要真实账号，也不会成功登录

# ---------- 判据汇总 ----------
# 成立（三条必须同时）：
#  A 封装 post(e,t,...) 的首条语句就是 console.log(t)（t 即请求体）；
#  B 目标调用（登录/改密/提现）确实走这一封装实例，别名链能对上；
#  C bundle 与线上一致（Content-Length / sha256 吻合）。
# 不成立 / 别夸大：
#  - 有 console.log 但目标调用不走该封装 → 不构成口令泄露；
#  - 生产构建若启用 drop_console（terser/esbuild）则失效，必须审线上那份产物；
#  - 不影响服务端鉴权强度，定 low；不要写成"账号接管"。
# 常见失败原因：
#  - 抄死 bundle 哈希 → 构建更新后 404 或回落 637B SPA 壳；必须从壳页现取；
#  - 只下入口 bundle，主逻辑在另一份更大的 bundle 里；
#  - 走代理（--noproxy '*' 缺失）。