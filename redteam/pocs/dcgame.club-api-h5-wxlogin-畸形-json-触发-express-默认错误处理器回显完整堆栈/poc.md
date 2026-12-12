# Express/body-parser 畸形 JSON 触发默认错误处理器 → 完整堆栈与部署路径泄露

## 前置条件
- 目标为 Node.js/Express，请求体交给 body-parser 的 json() 中间件解析；
- 未设置生产环境错误处理（NODE_ENV != production），Express 默认错误处理器仍在用——它会以 HTML 形式回显 err.stack；
- 存在匿名可达、接受 POST + Content-Type: application/json 的 JSON 接口（本例为登录类接口 /api/h5/wxlogin）。

## 复现
```
curl -s -X POST https://<TARGET>/api/h5/wxlogin \
  -H "Content-Type: application/json" \
  -H "User-Agent: Mozilla/5.0" \
  -d '{"code":' -w "[%{http_code}]"
```
关键：body 是一段被截断的 JSON（`{"code":` 后没有值），JSON.parse 抛
`SyntaxError: Unexpected end of JSON input`，body-parser 未捕获，冒泡到 Express 默认错误处理器。

## 判据（成立的样子）
- HTTP 400，响应 Content-Type 为 text/html（而非应用自己的 JSON 信封）；
- HTML 页内含完整 SyntaxError 堆栈，首行 `SyntaxError: Unexpected end of JSON input`，且出现 `at JSON.parse`；
- 栈帧暴露服务器绝对路径，形如：
  `at parse (/home/ubuntu/dcwangyu/server/node_modules/body-parser/lib/types/json.js:96:19)`

## 情报价值
- 确认技术栈与运行模式：Express + body-parser，非生产模式（默认错误处理器在服役）；
- 部署绝对路径（/home/<user>/<项目>/server）→ 后续找源码、配置文件、日志时的路径线索（LFI/任意文件读可直接按此拼）；
- Node 版本相关栈帧可辅助判断 Node 版本区间。

## 失败时的常见原因
1. NODE_ENV=production：默认错误处理器不回显 stack（只回 err.message 或笼统页面）→ 换其他必抛异常的点试，或找 dev/staging 实例；
2. 应用注册了自研错误中间件并返回 JSON {code:...} → 错误处理被接管，本条不成立；
3. 前置网关/WAF 拦截畸形 body（400/413 但无堆栈）→ 试只缺结尾引号/逗号等"截断得更轻"的变体；
4. Content-Type 不是 application/json → body-parser 不走 json 分支，不会抛 SyntaxError；
5. 路由不存在/方法不对：先用 404/405 差异确认接口存在，再打 body。

## 泛化打法
任意接受 JSON body 的 Express 接口都值得用截断 JSON 探一次：`{"a":`、`{`、`[`、`[`——凡回 text/html + SyntaxError 堆栈即命中。匿名、单请求、零副作用，侦察阶段成本低、收益稳定（技术栈确认 + 绝对路径）。