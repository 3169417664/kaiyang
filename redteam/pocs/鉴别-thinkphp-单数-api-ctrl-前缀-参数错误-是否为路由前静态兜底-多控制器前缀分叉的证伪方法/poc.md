# 单数 /Api 前缀「参数错误」是否为路由前静态短接 —— 证伪流程与裁定

## 0. 判据族（先记住，全程只认这一张表）

| 响应 | 含义 | 定级含义 |
|---|---|---|
| 200 / 49B / `{"status":0,"message":"参数错误"}`，**任意路径变体 sha256 相同** | 前缀级静态短接（在动作分派/参数解析之前返回） | info，不可利用 |
| 404 / 936B / `<h1>非法操作:index</h1>` | 真实 ThinkPHP5 分派器（控制器或动作不存在） | 对照组 |
| 200 / 108B / AES → `{"message":"Key错误","code":1005}` | 复数 `/Apis` 全局签名 Key 门 | 对照组 |
| 带签名 → `{"code":1002}` 请先登录 / 200 + 真实数据 | 真实业务层（攻击面在这里） | 对照组 |
| 整页 466 / WAF 页 | 频率触发防火墙 | 非结论，冷却重试 |

## 1. 复现脚本（bash）

```bash
T="https://<TARGET>:<PORT>"
# 若直连 /Api* 被 WAF 拦（本例 466），改走代理：
# P="-x http://<proxy_host>:80"        # 注意：直连出口与代理出口结果可能不同，结论必须同出口取得
OUT=./recheck; mkdir -p $OUT

req() {  # req <name> <path>
  curl -sk $P --path-as-is -o "$OUT/$1.body" -w "$1  %{http_code} %{size_download}\n" "$T$2"
  sleep 6        # 降频，防 WAF 466 粘滞
}

# --- 1) 基线 + 路径变体矩阵 ---
req a1 "/Api/Deposit/getUserMoney"
req a2 "/Api/Deposit/q"
req a3 "/Api/Deposit/$(openssl rand -hex 32)"          # 64 字符随机动作名
req a4 "/Api/Deposit/./x"
req a5 "/Api/Deposit//x"
req a6 "/Api/Deposit/x/y/z"                             # 三段
req a7 "/Api/Deposit/$(printf 'A%.0s' $(seq 1 200))"    # 200 字符超长段

# --- 2) ★ 判据核心：逐字节相同 ---
sha256sum $OUT/a{1..7}.body
#   全部 = d9ad246181e9789bd89e9e34f266033d662cd7f96c16f50915df528a67662290
#   ⇒ 动作名/段数/长度/点段均不影响响应，未进入分派器

# --- 3) 阴性对照：真实 TP5 分派页是另一个响应族 ---
req a9 "/Api/Index/nonexistent"
#   => 404 936  <html>...<h1>非法操作:index</h1>...
head -c 200 $OUT/a9.body

# --- 4) 阳性对照：三族响应可区分 ---
curl -sk $P -o $OUT/b1.body -w 'b1  %{http_code} %{size_download}\n' "$T/Apis/Deposit/getUserMoney"
#   => 200 108B（AES 密文）→ 解密 = {"status":0,"message":"Key错误","code":1005}

# --- 5) 决定性反证：真实动作名逐个补参，单数前缀仍不变 ---
for act in getUserMoney withdraw withdrawBank getLastBank; do
  req "p_$act" "/Api/Deposit/$act?uid=1&id=1&card_id=1"
  curl -sk $P -o "$OUT/p_${act}_post.body" -w "POST $act %{http_code} %{size_download}\n" \
       -d 'uid=1&id=1&card_id=1' "$T/Api/Deposit/$act"
  sleep 6
done
sha256sum $OUT/p_*.body     # 仍全部 = d9ad2461...  ⇒ 参数不被消费
```

## 2. 实测记录（本环境）

- 出口：CN HTTP 代理 `1.20.178.200:80` / `1.10.248.242:80` / `1.10.248.249:80` → 源站（CDN）`138.113.36.182`；直连 `/Api*` 会被 466 网站防火墙拦，故一律走代理。
- a1~a8 共 7 个有效变体（`./x`、`//x`、64 字符随机、三段、200 字符超长段）**全部** `200 / 49B`，
  `sha256 = d9ad246181e9789bd89e9e34f266033d662cd7f96c16f50915df528a67662290`（逐字节完全相同）。
- 阴性对照 `/Api/Index/nonexistent` → `404 / 936B /「非法操作:index」`，与 49B **完全不同族**。
- 阳性对照：`/Apis/Deposit/getUserMoney` 无签名 → `108B / {"code":1005} Key错误`；
  签名 POST `/seo/get?s=/Index/getCountryPrefix` → `200 / 1688B` 真实国家区号数据（解密正常）。
- 由前端 chunk JS 还原出的 Deposit 22 个动作（withdraw / withdrawBank / getLastBank / getUserMoney…）
  在真实面（`/Apis` + `PCWEBSIT`+`auth_key` 签名）上：无签名 1005、带签名 1002「请先登录」；
  同一批动作名打到单数 `/Api/Deposit/*` 并补参，仍是 49B 逐字节不变。
- 一个超时样本（`//x` 首次 `000 / 0B`）按作废处理，重发后为 `200 / 49`。

## 3. 判定

1~4 四条全部命中 ⇒ 单数 `/Api/Deposit/*` 返回的 49B「参数错误」是**前缀级静态短接**：
动作名与参数一律不被消费，无数据回显、无写入口，**未进入 Deposit 控制器业务逻辑 ⇒ 不构成未授权**。
原 finding（medium：单数 /Api 绕过 Key 门进入 Deposit 控制器业务层）**降级为 info**。

## 4. 报告口径

- 标题：`<前缀> 前缀级静态短接，动作与参数未被消费，非未授权入口`。
- 攻击面边界如实写：真实充提/银行卡面 = `POST /Apis/Deposit/<action>` + `PCWEBSIT`+`auth_key` 签名 + 登录态
  （无签名 1005 / 有签名无登录 1002）。
- 不把该 49B 计入未授权漏洞数，不据此推断"控制器可免签访问"。