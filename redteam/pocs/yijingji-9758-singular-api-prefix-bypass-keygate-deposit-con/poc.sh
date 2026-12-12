# ============================================================
# 【已作废 2026-11-03】原 medium 结论被 finding #41 复核推翻，severity = info
# 以下脚本保留仅作历史记录：步骤 1/2 的响应差异是真的，但步骤 2 的
# 推论（"已进入 Deposit 控制器业务逻辑（参数校验阶段）"）是错的 —— 它是
# 前缀级静态短接，详见 kb #608。步骤 5 的"补参数找 IDOR"没有任何价值。
# ============================================================

T="https://www.yijingji.club:9758"
# 本例经 CN HTTP 代理到达，可加 -x http://<proxy>:80；直连 /Api* 会被 466 WAF 拦

# ---------- 0) 对照组：复数 /Apis 的全局 Key 门 ----------
curl -sk -o - -w '\n%{http_code} %{size_download}\n' \
  "$T/Apis/Deposit/getUserMoney"
# HTTP 200  140B  {"status":0,"message":"Header_Key错误","code":1005,"show_error":1}
# （注：复核轮次为 108B / {"message":"Key错误","code":1005}，字节数随加密体浮动，判据看 code:1005）

# ---------- 1) 换单数前缀：同一控制器同一动作 ----------
curl -sk -o - -w '\n%{http_code} %{size_download}\n' \
  "$T/Api/Deposit/getUserMoney"
# HTTP/2 200  content-type: text/html; charset=UTF-8  49B
# {"status":0,"message":"参数错误"}
# 【更正】这**不是**"进入业务逻辑"，而是前缀级静态短接，见下方复核段

# ---------- 2) 动作名无关：任意第三段都落到同一响应 ----------
curl -sk --path-as-is -o a2.body -w '%{http_code} %{size_download}\n' "$T/Api/Deposit/q"
curl -sk --path-as-is -o a3.body -w '%{http_code} %{size_download}\n' "$T/Api/Deposit/$(openssl rand -hex 32)"
curl -sk --path-as-is -o a4.body -w '%{http_code} %{size_download}\n' "$T/Api/Deposit/./x"
curl -sk --path-as-is -o a6.body -w '%{http_code} %{size_download}\n' "$T/Api/Deposit//x"
curl -sk --path-as-is -o a7.body -w '%{http_code} %{size_download}\n' "$T/Api/Deposit/x/y/z"
curl -sk --path-as-is -o a8.body -w '%{http_code} %{size_download}\n' "$T/Api/Deposit/$(printf 'A%.0s' {1..200})"
# 全部 200 49 —— 但这是"不被消费"，不是"不按动作分派"

# ---------- 3) 阴性对照：真实 TP5 分派页 ----------
curl -sk --path-as-is -o a9.body -w '%{http_code} %{size_download}\n' "$T/Api/Index/nonexistent"
# 404 936B  <h1>非法操作:index</h1>   ← 这才是控制器真实响应族

# ---------- 4) ★ 决定性判据 ----------
sha256sum a2.body a3.body a4.body a6.body a7.body a8.body
# 全部 d9ad246181e9789bd89e9e34f266033d662cd7f96c16f50915df528a67662290
# ⇒ 前缀级静态短接，动作与参数一律不被消费 ⇒ 定 info，不可利用

# ---------- 5) 原"下一步"（作废，别做）----------
# 原文建议：把 49B 当信号，对 /Api/Deposit/<动作> 补 GET/POST 参数找 IDOR。
# 复核已证明补参数（含由 chunk JS 还原的真实动作名 + uid/id/card_id）仍 49B 逐字节不变，
# 该方向 0 价值。真实面走 /Apis + PCWEBSIT/auth_key 签名 + 登录态。

# ---------- 判据汇总（修订后）----------
# 200 / 108B / {"code":1005} Key错误                 => 复数 /Apis 全局签名门
# 200 / 49B  / 任意变体 sha256 全同                  => 单数前缀静态短接（info，不可利用）
# 404 / 936B / <h1>非法操作:xxx</h1>                  => 真实 TP5 分派器
# 带签名 → code:1002 请先登录 / 200 + 真实数据        => 真实业务层（攻击面在此）
# 整页 466 / WAF 页                                   => 频率过高，非结论，降频重试