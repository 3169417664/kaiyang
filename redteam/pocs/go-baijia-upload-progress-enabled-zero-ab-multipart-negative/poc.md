# A/B multipart 对照法（upload_progress.enabled 判定 · 零载荷）

机理：session.upload_progress.enabled=1 时，multipart POST 中的 PHP_SESSION_UPLOAD_PROGRESS 字段在 rfc1867 解析期触发 php_session_initialize → 无 Cookie 请求会收到 Set-Cookie: PHPSESSID=<新sid>；=0 时与去掉该字段的同型请求完全一致。

判据三维：① Set-Cookie 有无（主判据）② body 长度差 ③ 时延差。

流程（4 发，单 keep-alive 连接）：
1. GET 一个已知 session_start() 页面作阳性对照（确认 PHP session 机制正常工作、能签发 Set-Cookie）
2. POST <稳定接收面> multipart A：form 字段 PHP_SESSION_UPLOAD_PROGRESS=<测试串> + 1 个普通 file 字段（几百字节），无 Cookie 头
3. POST 同型 B：去掉该字段，其余字节一致，无 Cookie 头
4. 边界模糊/需确认稳定性时 A 形态复测 1 发

判定：
- A 有 Set-Cookie、B 无 → enabled=1，php2shell OOM Chain 前置成立
- A/B 双无 Set-Cookie + 阳性对照正常签发 → enabled=0（最简一致解释），Chain 前置缺失
- A/B 双有 Set-Cookie → 接收面脚本自身 session_start() 污染，换接收面重投对照对

注意：body 里的业务随机值（如 vid/sid）会造成 sha 每发不同，判读时只看结构同型性与长度，不要拿整体 sha 当分叉判据。

本次实测（go-baijia.com.cn，2026-11-03）：R1 GET /admin/login.php → Set-Cookie 正常签发 26 字符 [0-9a-v] sid（阳性）；R2(A) vs R3(B) vs R4(A复测) 全部 200/473B/零 Set-Cookie/Δ1.3ms → enabled=0。