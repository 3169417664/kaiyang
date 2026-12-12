# 视频生成中转站 /v1/videos 参考素材字段服务端 URL 抓取（字面量内网校验可绕过）

## 1. 结论

`POST /v1/videos` 的参考素材字段由**本站服务端**在同步阶段发起 HTTPS 抓取，抓取成功才建任务。
内网防护只做 **URL 字面量**匹配，不做 DNS 解析后的 IP 判定：

- 被拦（字面层）：`https://127.0.0.1:888/`、`https://10.0.0.1/`、`https://169.254.169.254/`、
  `https://2130706433/`、`https://0x7f000001/`、`https://localhost/`、以及任何 `http://` URL
- 被放行（进入真实抓取）：`https://127.0.0.1.nip.io/x.png`、`https://<ip>.sslip.io/x.png`、
  `https://localhost.localdomain/`、`https://<任意公网IP>.nip.io/`、`https://<公网域名>:8080/:8443/:9999/`

因此这是一个**可被外部触发、可做内网连通性/时延探测**的服务端请求原语（盲打）。

## 2. 前置条件

1. 目标站点有可用的会话凭证：dashboard 登录得到的 JWT（`Authorization: Bearer <JWT>`）或任一有效 `sk-`；
2. 该账号配额为正（配额为 0 时在参数校验后即被拦，到不了抓取阶段）；
3. 请求必须能打通应用层（必要时经出口代理），本机存在 HTTP_PROXY 时要显式绕开，否则拿到的是代理自己的错误页；
4. 选一个**支持参考素材**的模型；`resolution` 与 `ratio` 必须同时给，否则先报参数错误。

## 3. 字段名来源（重要）

前端 bundle 里能看到真实构造器，字段名不是 `image`/`video` 单数：

```
...c.video.length ? {videos: c.video} : {},
...c.image.length ? {images: c.image} : {},
...c.audio.length ? {audios: c.audio} : {}
```

在全量 JS chunk 里 grep `videos:c.video` / `images:c.image` 即可定位。

## 4. 基线请求体

```http
POST /v1/videos HTTP/1.1
Host: <target>
Authorization: Bearer <JWT>
Content-Type: application/json

{"model":"<支持参考素材的模型>","prompt":"probe","seconds":5,
 "resolution":"720p","ratio":"720x1280",
 "images":["<被测 URL>"]}
```

`images` / `videos` / `audios` 三个数组都可投，触发链路一致。

## 5. 四步判定法

### ① 阳性对照：证明服务端真的下载了
```json
{"images":["https://httpbin.org/image/png"]}
```
期望：`HTTP 200 {"id":"task_...","status":"queued","progress":0}`，耗时 7–12s。
用站点自己的静态资源（如 `/favicon.ico` 的绝对 URL）做第二组对照更干净。

### ② 阴性对照：证明不是"一律放行"
```json
{"images":["https://example.com/nonexist-zz.png"]}
```
期望：`HTTP 400 {"error":{"code":"reference_media_unavailable","message":"上传素材无法访问 (request id: ...)"}}`，
耗时 2–3s。**与 ① 的 200 形成正负分叉**。

### ③ 时延对照：证明抓取发生在本站服务端而非上游异步
```json
{"images":["https://httpbin.org/delay/10"]}
```
期望：同样的 400 `reference_media_unavailable`，但耗时 11.5s（对照 `https://httpbin.org:8443/image/png` 仅 3.4s）。
时延与目标响应时间线性相关 ⇒ 阻塞式抓取。

### ④ 字面层绕过：区分两个错误码
| 输入 | 错误码 | 含义 |
|---|---|---|
| `https://127.0.0.1:888/` | `reference_media_missing`（"仅支持公网 HTTPS URL…不支持内网地址"） | 被**字面量校验**拦下 |
| `http://127.0.0.1:1/a.png` | `invalid_request`（"参考素材须为任务期间有效的公网 HTTPS 地址"） | 协议/格式层拦下 |
| `https://127.0.0.1.nip.io/x.png` | `reference_media_unavailable` | **已进入抓取阶段** |
| `https://127.0.0.1.sslip.io/x.png` | `reference_media_unavailable` | 同上 |
| `https://localhost.localdomain/x.png` | `reference_media_unavailable` | 同上 |
| `https://<公网域名>:8080/image/png` | `reference_media_unavailable` | 端口未被字面层限制 |

判据一句话：**看错误码是不是 `reference_media_missing`**。是 → 被字面层拦；变成 `reference_media_unavailable` → 已经发起请求。

## 6. 探测脚本骨架

```python
import requests, time, uuid
B = "https://<target>"; TOK = "<JWT>"
S = requests.Session(); S.verify = False
S.headers.update({"Authorization": f"Bearer {TOK}", "Content-Type": "application/json"})

def probe(url, model="<model>", tmo=30):
    body = {"model": model, "prompt": "probe" + uuid.uuid4().hex[:6], "seconds": 5,
            "resolution": "720p", "ratio": "720x1280", "images": [url]}
    t = time.time()
    try:
        r = S.post(B + "/v1/videos", json=body, timeout=tmo)
        code = ""
        try: code = r.json().get("error", {}).get("code", "")
        except Exception: pass
        return r.status_code, code, round(time.time() - t, 2)
    except requests.exceptions.ReadTimeout:
        return "TIMEOUT", "", round(time.time() - t, 2)

for u in ["https://httpbin.org/image/png",          # 阳性
          "https://example.com/nonexist-zz.png",    # 阴性
          "https://httpbin.org/delay/10",           # 时延
          "https://127.0.0.1:888/",                 # 字面拦截
          "https://127.0.0.1.nip.io/x.png",         # 绕过
          f"https://<内网IP或管理面IP>.nip.io/x.png",
          "https://<公网域名>:9999/x.png"]:
    st, code, el = probe(u)
    print(f"{u:52} {st} {code:30} {el}s")
```
每个探针之间间隔 ≥2s，模型/参数不要复用同一个 prompt（有去重的话会短路）。

## 7. 能拿到什么 / 拿不到什么

**能拿到**：
- 内网/管理面是否可解析、是否接受 443（连接成功 vs 拒绝 vs 超时，表现为耗时与错误码分支）；
- 目标主机的外发能力与出口（可把 URL 指向自控 webhook，观察回调来源 IP）；
- 非标端口可达性（因为端口不在校验范围内）。

**拿不到（本类实现）**：
- 抓取内容回显：失败一律统一文案，无状态码/长度/内容透出；
- 明文 HTTP 目标：只接受 `https://`，`http://` 在格式层即被拒；
- 自签证书目标：TLS 校验失败直接归入 `reference_media_unavailable`，与"不可达"不可区分。

所以**不要**把 `reference_media_unavailable` 当成"端口开放"的证据 —— 只有它能与已知不可达地址产生稳定耗时差时才可读。

## 8. 失败/误判排查表

| 现象 | 原因 |
|---|---|
| 一直 `invalid_request` | 缺 `resolution` 或 `ratio`；或模型不支持参考素材；或 URL 非 https |
| 一直 `reference_media_missing` | URL 字面量里有回环/私网/十进制/十六进制 IP 或 `localhost` —— 换 `<ip>.nip.io` 形态 |
| 全 407/403/HTML 错误页 | 走了本机 HTTP 代理，加 `--noproxy '*'` / `Session.trust_env=False` |
| 阳性对照也 400 | 配额为 0、账号被限、或模型名错 |
| 耗时全部 ~2s | 没有真的发起抓取，检查是不是被字面层或配额层截住 |
| 同一 URL 第二次变快 | 结果/负缓存，URL 加随机 query 或换子路径 |