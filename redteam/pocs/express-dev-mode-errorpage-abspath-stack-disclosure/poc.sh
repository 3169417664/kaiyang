# 指纹
#   响应头 X-Powered-By: Express
#   错误体是 <pre> + HTML 转义后的 JS 栈（Express development errorhandler 默认输出）

# ---- 实测报文（脱敏） ----

# 1) 415 Unsupported Media Type  ← 最稳定的入口路径泄露
POST / HTTP/1.1
Host: node2.<brand>.com:444
Content-Type: application/json; charset=iso-8859-1
Content-Length: 2
{}
->
HTTP/1.1 415 Unsupported Media Type
Content-Length: 1046
X-Powered-By: Express

<body><pre>UnsupportedMediaTypeError: unsupported charset "ISO-8859-1"<br>
    at jsonParser (/root/node_modules/body-parser/lib/types/json.js:127:12)<br>
    at Layer.handle [as handle_request] (/root/node_modules/express/lib/router/layer.js:95:5)<br>
    ...
    at /root/mola/mola.js:34:3</pre></body>

# 2) 400 Bad Request：畸形 JSON
POST / HTTP/1.1
Host: node2.<brand>.com:444
Content-Type: application/json
Content-Length: 13
{"a":1,"b":
->
HTTP/1.1 400 Bad Request
Content-Length: 895

<body><pre>SyntaxError: Unexpected end of JSON input<br>
    at JSON.parse (&lt;anonymous&gt;)<br>
    at parse (/root/node_modules/body-parser/lib/types/json.js:89:19)<br>
    ...
    at IncomingMessage.emit (events.js:198:15)</pre></body>

# 3) 413 Payload Too Large：超限 body
POST / HTTP/1.1
Host: node2.<brand>.com:444
Content-Type: application/json
Content-Length: 200009
{"a":"AAAA...."}
->
HTTP/1.1 413 Payload Too Large
Content-Length: 1033

<body><pre>PayloadTooLargeError: request entity too large<br>
    at readStream (/root/node_modules/body-parser/node_modules/raw-body/index.js:155:17)<br>
    ...
    at /root/mola/mola.js:34:3</pre></body>

# ---- 阴性对照 ----
# 同主机另一端口（如 7684，生产实例/无全局 JSON 解析）：
POST / -H 'Content-Type: application/json' --data-binary '{"a":1,"b":'
-> HTTP/1.1 404  Cannot POST /
# 说明 444 是该节点上以 NODE_ENV=development 运行的实例

# ---- 同主机多端口 = 独立应用（finding_id=169 补测） ----
POST / HTTP/1.1
Host: node2.<brand>.com:5000
Content-Type: application/json; charset=iso-8859-1
Content-Length: 2

{}
->
HTTP/1.1 415 Unsupported Media Type
Content-Length: 1141

UnsupportedMediaTypeError: unsupported charset "ISO-8859-1"
    at jsonParser (/root/push/node_modules/body-parser/lib/types/json.js:127:12)
    at Layer.handle [as handle_request] (/root/push/node_modules/express/lib/router/layer.js:95:5)
    at expressInit (/root/push/node_modules/express/lib/middleware/init.js:40:5)

POST / HTTP/1.1
Host: node2.<brand>.com:5000
Content-Type: application/json
Content-Length: 11

{"a":1,"b":
->
HTTP/1.1 400 Bad Request
Content-Length: 845

SyntaxError: Unexpected end of JSON input
    at parse (/root/push/node_modules/body-parser/lib/types/json.js:89:19)
# 结论：5000 是独立部署的 push 应用（应用根 /root/push），与 444 的 /root/mola 不是同一应用；
# 同主机 7684 仍为生产模式（404 "Cannot POST /"）。逐端口探测才能覆盖全部实例。

# ---- 实例 B：容器化日志收集器（2026-11-19，finding_id=350） ----
# 目标：零鉴权日志上报收集器 log-push.<platform>.xyz（Express，HTTP/2，容器部署 → 部署根为 /app）
# 与实例 A 的差别只有部署根形态（/app 而非 /root）与 Node 版本帧（events.js:201 / task_queues.js:84 → Node 12.x 区间）。

POST / HTTP/2
Host: log-push.<platform>.xyz
Content-Type: application/json
Content-Length: 15

{"projectName":
->
HTTP/2 400
content-type: text/html; charset=utf-8
x-powered-by: Express

<pre>SyntaxError: Unexpected end of JSON input<br>
    at JSON.parse (&lt;anonymous&gt;)<br>
    at parse (/app/node_modules/body-parser/lib/types/json.js:89:19)<br>
    at /app/node_modules/body-parser/lib/read.js:121:18<br>
    at invokeCallback (/app/node_modules/raw-body/index.js:224:16)<br>
    at IncomingMessage.onEnd (/app/node_modules/raw-body/index.js:273:7)<br>
    at IncomingMessage.emit (events.js:201:15)<br>
    at processTicksAndRejections (internal/process/task_queues.js:84:9)</pre>

# 正控对照：同一接口合法 JSON 正常受理，证明 400+栈是解析失败路径特有、可稳定复现
POST / HTTP/2
Host: log-push.<platform>.xyz
Content-Type: application/json

{"projectName":"<proj>","tag":"<proj>-web-prod","level":"error","msg":"<marker>"}
->
HTTP/2 200
content-type: text/plain; charset=utf-8
content-length: 2

OK
# 注：该路径同时存在匿名可写（合法体直接 200 "OK"），所以本接口既是信息泄露面、
#     也是「日志注入 / 伪造上报数据」面的入口，后续可针对读侧（日志查看后台）做回读验证。

# ---- 从回显里能稳定提取的情报 ----
#   /root/mola/mola.js:34:3                应用部署绝对路径 + 入口文件 + 行号（裸机 Node）
#   /root/push/...                         另一独立应用根（多端口实例）
#   /app/node_modules/...                  容器部署的工作目录根（Docker 常见 WORKDIR=/app）
#   /root/node_modules/body-parser/...     依赖安装根与 body-parser/raw-body 版本目录
#   events.js:198:15 / events.js:201:15    Node 运行时版本区间线索（198→Node 10/11，201→Node 12）
#   task_queues.js:84:9                    Node 12.x 内部帧（进程内调度）
#   默认 100kb body 限制                    确认走默认 body-parser 配置