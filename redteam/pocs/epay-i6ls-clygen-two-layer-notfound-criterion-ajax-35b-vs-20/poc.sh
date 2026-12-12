# 判据：本组部署「路由是否存在」必须用两级口径，缺一即假阴性

## 一句话

fe.i6ls.com / pay.clygen.com（同镜像，EdgeOne + nginx）有两层不同的「不存在」表达，**裸 UA 只看到外层那层**：

| 层 | 触发条件 | 形态 | 含义 |
|---|---|---|---|
| 前端/catch-all 层 | 裸 UA、无 AJAX 头 | **2020B** `8fe1101234f9a14f39707e58becc61fd`，正文 `<title>404 - 页面不存在</title>` | 只能说明「这个 URL 形态没被前端路由到」，**不足以否定根级 .php 存在** |
| 应用层 | 带 `X-Requested-With: XMLHttpRequest` + 同域 `Referer` + `Accept: application/json` | **35B** `797f3bcde02d20679df645d6efdbf4e2`，正文 `{"code":404,"msg":"page not found"}` | 真正的**模块级未命中**，等价「文件/控制器不存在」 |

## 为什么这个区分致命

同一条 `/getshop.php`：
- 裸 UA → 404/2020B（看起来"文件不存在"）
- 带 AJAX 头 → 35B（cold_digest #114458 记录）
- 而同批 `/index.php` → 200/**13975B**（真实首页）

⇒ 如果只发裸 UA 就下结论，会把**活着的根级 .php 判成不存在**。本任务 i115096 第一轮就犯了这个错，写下"本组部署 .php 一律被 catch-all 吞掉"，差点误杀并行的 #115097（其核心正是 /getshop.php /gold.php /cashier.php）。

## 正确的判活流程（3 步，缺一不可）

```bash
H='https://fe.i6ls.com'          # 或 https://pay.clygen.com
UA="$ARTEX_UA"
A=(--noproxy '*' -sk -m 25 -H "User-Agent: $UA" \
   -H 'X-Requested-With: XMLHttpRequest' \
   -H "Referer: $H/user/" \
   -H 'Accept: application/json, text/plain, */*')

# ① 阳性对照（必须先做，证明这批请求的路由层是通的）
curl "${A[@]}" "$H/paypage/success" | wc -c     # 期望 1322（真实 weui 业务页）
curl "${A[@]}" "$H/gold?out_trade_no=x"  | wc -c # 期望 3077（真实 HTML 业务页）

# ② 目标探测
curl "${A[@]}" -w '\n%{http_code} %{size_download}\n' "$H/<目标路径>" | tee t.body; md5sum t.body

# ③ 随机路径对照（证明 35B 是"未命中"而不是"全局兜底"）
curl "${A[@]}" "$H/zzq_none_random_9f3a2" | md5sum   # 期望同 797f3bcd…
```

## 判读表

| 带回显 | 结论 |
|---|---|
| 35B / md5 `797f3bcd…` | **模块级未命中 = 不存在**（与随机路径同形即确认） |
| 业务 JSON / HTML / 文件流（非 35B 非 2020B） | **存在**，按业务语义继续 |
| 2020B / md5 `8fe11012…` | **不确定**，必须换 AJAX 头重测，或改用带 .php 的根级形态 |
| 5B `No id` / 1334B `fd707e9a…` / 1331B `39055ad3…` | 命中 epay wxtrans 脚本本体 |
| 401/35B `login required`（`{"code":401}`） | 门在、控制器存在但需会话 |

## 子目录级例外（别把"被吞"外推）

`/paypage/` **这一个子目录**确实只认无后缀映射：
- `/paypage/success` → 200/1322B ✅
- `/paypage/success.php`、`/paypage/error.php`、`/paypage/submit.php`、`/paypage/red.php`、`/paypage/<随机名>.php` → 全 404/2020B ❌

这**不能外推到站点根级**：`/index.php`(13975B)、`/api.php`(27B)、`/getshop.php`（带头 35B，裸 2020B）都是活的。

## 复用边界

- 本判据只对「同镜像/EdgeOne 前置」的该组资产成立；换镜像先跑 ① 阳性对照重新标定。
- 2020B 与 35B 的 md5 只在该组部署稳定；跨镜像必须重算。