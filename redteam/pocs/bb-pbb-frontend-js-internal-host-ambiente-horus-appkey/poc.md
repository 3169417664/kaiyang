# 门户公开前端 bundle 泄露内部/环境主机名与客户端 appKey（PBB 类静态应用）

## 漏洞定性

门户的 Angular 静态应用整棵 `docs/dist` 目录是匿名可读的，其中业务 bundle 直接写死了**运行环境路由表**：

- `servicos/chatbot-horus.js`：按 `id_servidor` 前缀把请求映射到不同内部主机（生产 / homologação / 开发三套并存），
  并硬编码聊天客服（Horus）客户端的 `window._appKey`；随后调 `$http.post("/pbb/rest/WsHorus/token")`。
- `componentes/global/estatisticas.js`：埋点脚本，泄露内部统计主机路径、内部域名与开发环境域名（注释形式）、GTM 容器 id。
- 门户页内联的 `portalParam.id_servidor`：**只是无密钥 Base64**，解码即得内部服务器命名
  `pxlNwebNbNNN_web-pbb-https-N_externo`（pxl / hxl 等前缀对应不同环境）。

不是凭据泄露，也不构成直接入侵；价值在于**内网主机命名与环境拓扑地图**（非生产环境通常 WAF/鉴权更薄）。

## 前置条件

- 目标门户 443 公网可达，静态资源目录未加鉴权。
- 不需要任何 Cookie / Token / 账号。
- 本机有系统代理/fake-ip 时必须 `curl --noproxy '*'`（Python 用 `requests(trust_env=False)`），
  否则代理页会造出假 200/假 JS —— 这是本类第一误报源。
- `base64` 命令（或 python `base64.b64decode`）。

## 复现

### 1) 环境路由表 / 客户端 appKey

```bash
HOST=https://<PORTAL_HOST>
UA='Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sS --noproxy '*' -A "$UA" -D horus.hdr \
  "$HOST/pbb/app/docs/dist/js/servicos/chatbot-horus.js" -o horus.js

grep -nE 'appKey|desenv|homolog|\.hm\.|www[0-9]+\.' horus.js
```

实测（HTTP 200 / `text/javascript` / 1270B）正文关键片段（脱敏为结构示意，实际取回即原文）：

```js
window._appKey = "<6位客户端key>";
var hostAmbiente = "//www100.<env>.bb.com.br";        // 开发环境
// pxl 前缀 → "//www100.bb.com.br"                      // 生产
// hxl 前缀 → "//www100.hm.bb.com.br"                   // homologação（合规/准生产）
$http.post("/pbb/rest/WsHorus/token", ...)
```

### 2) 埋点 bundle 的内部统计主机与开发域名

```bash
curl -sS --noproxy '*' -A "$UA" \
  "$HOST/pbb/app/docs/dist/js/componentes/global/estatisticas.js" -o est.js

grep -nE 'https?://[A-Za-z0-9.-]+|GTM-[A-Z0-9]+' est.js
```

实测（200 / 9096B）含：

```
//www57.<domain>/eni/APPS/arquivos/id.js
var u = "https://eni.<domain>/";
//var u = https://webanalytics.desenv.<domain>/     ← 开发环境域名（注释残留）
GTM-XXXXXXX
```

### 3) id_servidor 只是 Base64（解出内部服务器命名）

```bash
curl -sS --noproxy '*' "$HOST/pbb/s001t009p001,<num>,<num>,0,1,1,1.bb" -o portal.html
grep -oE "id_servidor[^,;&\"']{0,120}" portal.html | head -n 5
```

```bash
echo 'cHhsMXdlYjJiMDM5X3dlYi1wYmItaHR0cHMtMV9leHRlcm5v' | base64 -d
# pxl1web2b039_web-pbb-https-1_externo
```

批量：

```bash
python3 - <<'PY'
import re, base64, sys
html = open('portal.html', encoding='utf-8', errors='ignore').read()
vals = set(re.findall(r'[A-Za-z0-9+/]{16,}={0,2}', html))
out = set()
for v in vals:
    try:
        s = base64.b64decode(v + '=' * (-len(v) % 4)).decode('utf-8', 'ignore')
    except Exception:
        continue
    if re.fullmatch(r'[a-z0-9]+web[a-z0-9]+_web-[a-z0-9-]+_externo', s):
        out.add(s)
for s in sorted(out):
    print(s)
print('total:', len(out), file=sys.stderr)
PY
```

实测同一门户可解出上百组不同取值，全部形如 `pxl1web1b0xx_web-pbb-https-N_externo`。

## 判据清单

| 现象 | 结论 |
|---|---|
| 200 + `text/javascript` + 正文含 `appKey` 与两个以上 `wwwNNN` 内部主机 | 环境路由表泄露成立 |
| `estatisticas.js` 含内部统计主机路径 / `desenv` 域名 / GTM id | 埋点侧泄露成立 |
| `id_servidor` 值 `base64 -d` 得到 `*_web-*-https-N_externo` | 命名清单泄露成立（非加密） |
| 200 但 body 是 HTML / 代理欢迎页 | 代理污染，加 `--noproxy '*'` |
| 403/404 且 UA 为空 | 边缘策略，补浏览器 UA |
| 解出乱码 | 值被 URL 编码，先 urldecode |

## 后续利用方向

1. 用解出的 `pxl*/hxl*/wwwNNN` 主机名做 DNS 解析与 vhost 枚举，优先打 `hm.` / `desenv.` 非生产环境
   （通常复用同一套 `/pbb/rest/*` 接口，但没有生产级 WAF / 鉴权）。
2. 拿 `appKey` 作为 `/pbb/rest/*` 的客户端标识，配合前端 bundle 里提取的接口清单做未授权/越权探测。
3. 注意：本条结论仅为信息泄露（low），不要把它当作已取得权限。

## 失败常见原因

- 走代理池 / mitm 代理 → 假 200 或空 body（最高频）。
- 路径大小写不一致（`docs/dist/js` 严格区分）。
- 站点改版后 bundle 名/目录结构变化 → 从首页 HTML 的 `<script src>` 重新定位，不要硬编码。
- `id_servidor` 不在该 URL 模板里 → 换门户入口参数。