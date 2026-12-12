步骤：
1) 下载并解压插件资产：index.js（导出 initWasm/getBodyCrypto2/BodyCrypto2/UrlCrypto2）、crypto_rust_wasm_bg.js、crypto_rust_wasm_bg.wasm.base64.js（若响应是 gzip，先 gunzip 再按原路径回放）。
2) 在 crypto_rust_wasm_bg.js 末尾追加（原文件 export 保留）：
   const __P = (window.__plain = window.__plain || []);
   const __M = (window.__plain_meta = {in:0,out:0,dec:0,url:0,err:0});
   function __push(k, tag, s){ try{ __P.push({k,tag,seq:__P.length,t:Date.now(),s:String(s).slice(0,20000)}); if(k==='IN')__M.in++; else if(k==='OUT')__M.out++; else __M.url++; console.log('PLAIN_'+k, tag); }catch(e){__M.err++;} }
   for (const C of [BodyCrypto2, BodyCrypto]) { const o=C.prototype.encrypt_body_package, d=C.prototype.decrypt_body;
     C.prototype.encrypt_body_package=function(x){ __push('IN','BodyCrypto2.encrypt_body_package',x); const r=o.apply(this,arguments); __push('OUT','BodyCrypto2.encrypt_body_package',r); return r; };
     C.prototype.decrypt_body=function(x){ const r=d.apply(this,arguments); __push('DEC','decrypt_body',r); return r; }; }
   for (const C of [UrlCrypto2, UrlCrypto]) { const e=C.prototype.encrypt_url;
     C.prototype.encrypt_url=function(x){ __push('URL','UrlCrypto2.encrypt_url',x); const r=e.apply(this,arguments); __push('OUT','UrlCrypto2.encrypt_url',r); return r; }; }
   index.js 里加一行 window.__glue_marker=1 作为命中自证。
3) Playwright(launch_persistent_context, headless=False + xvfb, service_workers='block') 用 page.route 把三个 /assets/packages/crypto_wasm_plugin/assets/wasm/* 路径 fulfill 为本地文件（Content-Type: application/javascript），同时 route main.dart / flutter_bootstrap 用原版。
4) 等 app 自己 import 插件（首个加密请求时才懒加载，t+15~30s），用 window.__plain_meta.in>0 + __glue_marker 判定命中；只 hash 路由切换会在同一文档累积计数，整页 reload 会归零。
5) 对齐：插件 OUT 形如 {"data":"<base64>","nonce":"..","timestamp":"..","sign":".."}，浏览器实际 post_data 就是 data 字段（base64 逐字节相等）；URL OUT 形如 /RkdPDQX... 与 URL IN 的 /eb-web-api/... 成对出现，可直接还原 x-original-path 映射。头里再取 request-hash/dt-* 全套。
坑：别去 hook main.dart 里的 bII/bIJ.b5_（模块加载路径不止这一处，且 deferred 分片里还有调用）；也别用 sendBeacon 外发（PNA 常被拦，0 送达），直接 console.log + Page/Runtime 事件回取更稳。