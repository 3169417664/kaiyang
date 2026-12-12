## 现象
GET https://auto-insurance.money.com/kube/decisionhandler/?product=auto&slideTree=default&wizsid=<uuid>&mobile=0&zzq=<8hex>&base=<b64url(url)>
当 base 的 base64url 串里出现 `_` 时，服务端返回 **HTTP 400 / 37B `{"msg":"Exception Occurred","err":{}}`**；去掉 `_` 后同一语义 URL 正常返回 200。

## 判据（实测）
- 首轮 10 发：3 发 400 的 base64url 全部含 `_`；6 发 200 的全部不含 `_`。
- A/B：`/debug/configz?x=`（含 `_`）→ 400/37B；改成 `/debug/%63onfigz?x=`（百分号编码路径字符，编码后不含 `_`）→ 200/382B（tree:null）。语义完全相同，只差编码。

## 成因
urlsafe base64 用 `_` 表示 6-bit 值 63；当 `?`（0x3F）落在 3 字节块的末位（索引 ≡ 1 mod 3）时，编码必然产生 `_`，被服务端 base64 解码器拒绝（Node 标准 Buffer 可能宽容，此实现不宽容）。

## 用法
1. 发送前离线校验：`python3 -c "import base64,sys;b=base64.urlsafe_b64encode(sys.argv[1].encode()).decode().rstrip('=');print('_' in b, b)" "<inner-url>"`。
2. 若含 `_`，用百分号编码移位：把路径中任一字符写成 `%XX`（如 `/debug/%63onfigz`、`/%76ersion`、`/%61pi`），或增删 query 字符改变对齐，直到编码不含 `_`。
3. **不要**把 400 当成「https/443 被前置拒绝」「上游返回语义」——它是解码失败，此时请求根本没发出去。

## 连带影响（重要）
早前将该 400 解释为「https scheme / `http+ :443` 被应用层前置拒绝」的负面结论（含 fact#22577、KB 同名 TLS/https 阴性条目）所在样本，base64url **全部含 `_`**，属同一致命污染；TLS/https 轴应视为**未测**，需用无 `_` 编码重测。
