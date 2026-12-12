查询走 https://fofa.info/result?qbase64=<base64(query)> ，页面内 __NUXT_DATA__ 的 result-search-assets-* 为结果（解析见 parse2.py）。实测（匿名/游客）：
- js_md5="<md5>"：可用，值=页面引用的 JS 文件内容 md5，且只覆盖被爬取 root 页面 HTML 里引用的入口 JS；懒加载 chunk 与子路径（如 /toobit3/static/js/...）不被索引 → 0 命中属覆盖度限制，不是"不存在"。
- body="<str>"：禁用，返回 [824001] 仅限注册用户及以上使用。
- body_hash="<n>"：禁用，返回 [820019] 仅限个人版及以上或消耗 F 点使用。
- js_name="x.js"：死字段（对已知存在的 bundle 也 total=0）。
- icon_hash=：可用（历史已验证）。
body_hash 算法（纯文本可复算）：MurmurHash3 x86_32，seed=0，输入为原始响应 body 字节。
  验证：body="error code: 1016\n"（17B，含尾换行）mmh3=317026170 == FOFA 对 aacnhtt8.abskao.com 的 body_hash。
  ！注意：HTML 页面不适用——14114B 后台 index.html 的 raw mmh3=170964577，而 FOFA 记录为 -559982662，且 +LF/CRLF/去标签/去空白/小写等 20+ 变体均不匹配（FOFA 对 HTML 疑做渲染/归一化），所以不能把 mmh3(本地HTML) 直接当 FOFA body_hash 用；有付费账号时要先用已知页校准。
Netlas 侧：app.netlas.io/api/responses/?q=... 对 http.body 与 http.body_sha256 有效（body_sha256 与本地 sha256 完全一致，可作 SHA256 内容 pivot）；http.body_md5、uri、path、host 等字段对阳性对照也静默返回空（未知字段不报错），不可当阴性。匿名访问需经 socks5h://127.0.0.1:17890，直连 403。
python mmh3 实现见 mm3.py（无需装 mmh3 包）。