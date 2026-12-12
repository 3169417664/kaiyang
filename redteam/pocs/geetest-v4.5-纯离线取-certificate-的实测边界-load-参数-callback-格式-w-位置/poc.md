1) load 接口：GET https://gcaptcha4.geetest.com/load?callback=geetest_<13位毫秒>&captcha_id=<id>&challenge=<uuid>&client_type=web&risk_type=slide&lang=en
   - callback 必须是 13 位毫秒时间戳，10 位秒级直接回 {"status":"error","error":"jsonp xss"}（服务端 JSONP 参数校验）
   - 返回 data 含 lot_number/payload(约 1KB base64)/process_token(64)/pow_detail{version,bits,datetime,hashfunc}/bg/slice 路径/gct_path；bits=0 表示无需 pow 计算
2) bg/slice 可 curl 直连 static.geetest.com 匿名下载（200，常见 300x200 与 80x80 RGBA），离线可算 gap：梯度 NCC 法与灰度 hole 法在本次样本上得 234/231（差 3px），NCC 次优峰 136 说明区分度可用
3) w 参数不在 gct4.5 JS：/v4/gct/gct4.5*.js 仅 3119B，是 hash 工具（window._gct=fn{...Fmhz...}、_lib.bzj5），无 AES/CBC/encrypt。真正的 w 加密在 1MB gcaptcha4.js 内，其字符串表用 decodeURI("%04%01M...")+XOR 自解码，静态 grep setLeft/userresponse/pow_msg/AES/CBC 全 0 命中；运行时 window.__cap 只暴露 $_BBFl(时间戳)/$_BBGz(bool) 与 onSuccess/getValidate/showBox 等公开方法，未暴露加密入口
4) 本地 gt_local.html 复现渲染：headless=new 与 headed（UA 非 HeadlessChrome）结果相同——body 仅 1168B、querySelectorAll('*')=16、无任何 geetest_* 元素、iframe=0、shadowRoot=0；预置的 JSON.stringify/XHR/fetch hook 捕获为空，即根本没走到构造待加密数据阶段。故"渲染层全灭"不是 headless 检测导致，而是该本地页/加载环境的问题
5) 业务侧：certificate（形如 <32hex>|2）有时效，跨小时复用会回 104；换 faCheckId 前必须新鲜生成