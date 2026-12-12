关键实现要点（供复用补丁信道，而非复用结论）：
1) context.route 必须窄匹配，只拦 `^https://static.sumsub.com/` 与 `api.sumsub.com/websdk/websdk.html`；对业务请求 route.continue() 会永久挂起。
2) 先 route.fetch 取 websdk.html，正则删除 integrity=... 与 crossorigin（各 60+ 处），否则 modulepreload 的 SRI 会拒绝改包。
3) 对 static.sumsub.com 的 JS 响应体匹配 `(\w+) as SnsCamera` 取模块局部名，在 export 语句后追加 `;try{var __C=<local>;var __I=__C.init;__C.init=async function(o){var r=await __I.call(__C,o);window.__SNS_INST=r;...;return r;}}catch(e){window.__SNSPATCH_ERR=String(e)}`。
4) 浏览器必须清空 ALL_PROXY/HTTP_PROXY/HTTPS_PROXY/NO_PROXY 且不加 --proxy-server，否则 api.sumsub.com 走代理会拿到 CF "Security check" HTML。
5) 结果：sessionStarted → startLivenessSession → InProgress{YELLOW} → 4 段 multipart 200 → 同 socket livenessFragment ×4 → Completed{} → Terminated{RED, deviceNotSecure, allowContinuing=false}。