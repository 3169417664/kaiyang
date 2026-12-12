适用条件：目标 API 只接受前端签名的请求体（如 Bull 栈 beforeSend 钩子经 PayloadUtility.compose() 注入 PHash/Stats，缺字段回 {"StatusCode":-98,"StatusDesc":"Only support encoding request"}），或 WAF/geo 墙导致明文重放不可行。

步骤：
1. 拉站点 index.html 列 <script src>，下载主 bundle；grep「beforeSend|PayloadUtility|compose|setRequestHeader」定位请求编码层（bundle 未混淆时直接可读；注意 token 取值链 getCriteria()→URL 参数 Token）。
2. 本机起无头 Chrome：chrome --headless=new --remote-debugging-port=9223 --proxy-server="socks5://<允许地区出口>" --user-data-dir=<dir> --remote-allow-origins='*' about:blank
3. 裸 CDP（websockets 库）：Page.addScriptToEvaluateOnNewDocument 注入 XHR/fetch 钩子，把 url/body/status/resp 推入 window.__cap；Page.navigate 到「带目标参数」的真实站点 URL（本例把泄露 token 拼进 &Token=，站点自身 getCriteria() 取用）。
4. 等待 20s 后 Runtime.evaluate 读 window.__cap → 站点自己签名发出的请求体与业务级响应全部到手。

坑：
- 本机 shell 有 http_proxy/ALL_PROXY 指向 mitmproxy：curl 访问 127.0.0.1 必须 --noproxy '*'；websockets>=14 会读代理 env 连 CDP 端口，必须 connect(..., proxy=None) 且先清 os.environ。
- 代理池 rotate/pin 可能不改真实出口 IP，先 curl api.ipify 核对；本机 socks5h://127.0.0.1:1082 通常是 FR VPS 出口。
- gocache 地区墙 403.6 页面里 grep ERR 字段（01-01-000/08-01-000）区分边缘节点。