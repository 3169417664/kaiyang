# NAStool Swagger UI / swagger.json 非预期全量接口泄露

## 前置条件
- 目标 NAStool 服务端口可达（常见非标高位端口，本例 :3003，HTTP 明文）
- 零 Cookie / 零 Token / 零账号
- curl 必须加 `--noproxy '*'` 直连。若本机或平台设置了 HTTP 代理，对高位端口 CONNECT 会 502 → 典型假阴性

## 复现步骤

### 1) 定位 Swagger UI 与文档地址
```bash
curl -sS --noproxy '*' -D ui.hdr -o ui.html "http://<IP>:<PORT>/api/v1/"
grep -o 'url: *"[^"]*"' ui.html
```
判据：HTTP 200 + `Content-Type: text/html`，body 为 Swagger UI 页面，页内配置 `url: "/api/v1/swagger.json"`。

### 2) 取全量接口清单（主判据）
```bash
curl -sS --noproxy '*' -D sw.hdr -o swagger.json "http://<IP>:<PORT>/api/v1/swagger.json"
python3 -c "import json;d=json.load(open('swagger.json'));print(d['swagger'],d.get('basePath'),len(d['paths']))"
```
判据：HTTP 200 + `Content-Type: application/json`；本例 Content-Length **190092B**、`"swagger":"2.0"`、`"basePath":"/api/v1"`、`paths=159`、`securityDefinitions={"Bearer Auth":{"type":"apiKey","name":"Authorization","in":"header"}}`。
路径中含大量高危写接口：`POST /brushtask/delete`、`/brushtask/run`、`/config/set`、`/config/restore`、`/site/cookie/update`、`/site/update`、`/plugin/install`、`/plugin/uninstall`、`/system/restart`、`/system/update`、`/download/start`、`/download/remove`、`/words/item/delete`。

### 3) 必须做：排除 SPA / 兜底页假阳性
同机器逐个探测并比对字节数：
```bash
for p in /swagger.json /openapi.json /apispec_1.json /swaggerui/swagger-initializer.js; do
  curl -sS --noproxy '*' -o /dev/null -w "$p %{http_code} %{content_type} %{size_download}\n" "http://<IP>:<PORT>$p"
done
```
本例全部返回 200/**9449B**/text/html 的同一份 index 兜底页 → 说明只有 `/api/v1/swagger.json` 是真 JSON。
再取业务首页确认业务本身有鉴权：
```bash
curl -sS --noproxy '*' -D - "http://<IP>:<PORT>/" -o home.html
```
本例 200、456789B、title「登录 - NAStool」，form action="/" method="post"，字段 username/password/remember/next；`/index` → 302 `/?next=%2Findex`。

### 4) 可利用性判定：159 条接口零凭据全量各发一发（决定定级，必做）
```python
# sweep.py 思路：读 swagger.json，按 (method, path) 逐条请求
import json, subprocess, time
d = json.load(open('swagger.json'))
base = 'http://<IP>:<PORT>'
for path, ops in d['paths'].items():
    for method in ops:            # 如 get/post/delete
        url = base + '/api/v1' + path
        cmd = ['curl','-sS','--noproxy','*','-m','20','-o','/dev/null',
               '-w','%{http_code} %{size_download}',
               '-H','Content-Type: text/plain','--data-binary','x','-X',method.upper(),url]
        subprocess.run(cmd); time.sleep(0.15)
```
本例结果（落盘 sweep_unauth.jsonl）：
| 响应 | 条数 | 说明 |
|---|---|---|
| 200 / 132B `{"code":403,"success":false,"message":"安全认证未通过，请检查Token"}` | 152 | 含 /user/list、/user/info、/config/info、/config/set、/site/list、/plugin/list、/brushtask/delete、/download/*、/subscribe/*、/words/* 全部读写接口 |
| 200 / 133B `{"code":401,...,"请检查ApiKey"}` | 6 | /service/mediainfo、/site/cookie/update、/site/sites、/site/statistics、/sync/directory/run、/sync/run |
| 400 / 161B `{"errors":{"username":"... Missing required parameter"},"message":"Input payload validation failed"}` | 1 | POST /user/login，参数校验层，非业务放行 |

**零条返回业务数据** ⇒ 泄露的是接口契约而非可调用能力 → info-expose / medium。

### 5) 同源旁证（独立 finding，勿混算）
同端口 `GET /console` → 200「Console // Werkzeug Debugger」，EVALEX=true、SECRET="<REDACTED>"、Console Locked（PIN 未解锁）；PIN 派生需 `uuid.getnode()`、`get_machine_id()` 等目标本地信息，未展开。该部分单独记账，仅作同一次部署疏漏的佐证。

## 判据汇总（三条同时成立）
1. `/api/v1/` 返回真 Swagger UI（页内含 swagger.json 地址），且不是各路径同字节数的兜底页；
2. `/api/v1/swagger.json` 返回可解析的 Swagger 2.0 文档（数万~数十万字节），paths 非空；
3. 业务首页仍为登录表单 → 属 Swagger 路由漏挂鉴权，不是"整站无鉴权"。
4. 加做第 4 步：若全量接口零凭据均被拦 ⇒ 降级为 info-expose；只要有一条返回业务数据 ⇒ 升级为 unauthorized。

## 失败时的常见原因
- 漏加 `--noproxy '*'`：代理 CONNECT 502 / TLS 改写 → 全阴性。
- 把 9449B 的 index 兜底页当成 Swagger：看 Content-Type 与各路径字节数是否完全一致即可排除。
- 只看 200 不看 Content-Type：兜底页也是 200。
- 版本/部署差异：前缀不一定是 `/api/v1/`，先从首页 JS 或 `/swaggerui/swagger-initializer.js` 里找实际文档地址。

## 后续利用
拿到清单后按 method 分类：先做只读 GET 的接口级非预期验证；写接口一律用不存在的 id / 无效参数做无副作用证明，禁止真实删除。
接口层鉴权已收口时（本例 159/159 被拦），这份清单的唯一价值是"暴露面索引"——需配合弱凭据命中、Token/ApiKey 泄露或某条路由装饰遗漏才有杀伤力；**不要把它当成访问控制验证入口或立足点**。