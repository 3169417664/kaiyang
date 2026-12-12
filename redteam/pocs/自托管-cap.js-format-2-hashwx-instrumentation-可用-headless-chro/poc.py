判据：目标页面存在 <div hidden id="...-cap-..." data-config='{"enabled":true,"endpoint":"https://cap.xxx/<key>/"}'> 且业务 POST 无 cap_token 返回 400「人机验证失败或已过期」。
步骤：
1 pg.goto(挂载页)；pg.evaluate: const w=document.createElement('cap-widget'); w.setAttribute('data-cap-api-endpoint',EP); document.body.appendChild(w); await 1.2s; token=await new Promise(r=>{w.addEventListener('solve',e=>r(e.detail.token)); w.solve});
2 把 token 放进业务 body 的 cap_token 字段提交（同源 fetch，带 X-Requested-With）。
3 token 单次有效：每单重新 solve（实测 2-3s）；同 IP 约 4 单/35s 后第 5 单 400，等 60s 恢复。
坑：不要手搓 PoW（sha256 字节布局易错且 instrumentation 脚本每次随机）；headless + executable_path=/usr/bin/chromium 实测可通过。