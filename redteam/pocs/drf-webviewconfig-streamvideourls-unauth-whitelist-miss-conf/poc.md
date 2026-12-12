# DRF 两条路由漏挂鉴权：全站配置 + 视频资产清单零凭据可读

## 一句话
`GET /api/v1/webViewConfig/` 与 `GET /api/v1/stream-video-urls/` 完全不发 `Authorization` 头即 200：
前者回全站 28 键配置（含 `admin_reset_pwd_totp` 安全策略开关、带 token 的外部短链、客服/群二维码、APP 下载地址），
后者回 485 条视频资产清单（Cloudflare Stream 客户子域 + 全部 m3u8/iframe）。
同前缀的兄弟路由匿名一律 401 ⇒ 属**鉴权白名单式漏配**，不是全站无鉴权。

## 前置条件
- 零账号 / 零 Cookie / 零 Authorization。
- `curl -sk --noproxy '*'` 直连（该站经平台 mitm 代理会 TLS EOF = 全阴性）。
- 串行 ≥2.6s，只读 GET，零写入。

## 复现步骤

### 1) 主判据：配置零凭据可读
```bash
H='https://<host>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl -sk --noproxy '*' -A "$UA" "$H/api/v1/webViewConfig/" -D cfg.hdr -o cfg.json -w '[%{http_code} %{size_download}B]\n'
```
命中：`200` + `content-type: application/json` + `{"code":0,"msg":"成功","data":{...}}`，data 内可见
`admin_reset_pwd_totp`、`service_url`（可能带 token）、`*_er_code`、`app_download` 等键。

### 2) 主判据：视频资产清单零凭据可读
```bash
curl -sk --noproxy '*' -A "$UA" "$H/api/v1/stream-video-urls/" -o sv.json -w '[%{http_code} %{size_download}B]\n'
jq '.data | length' sv.json     # 本实例 485
jq -r '.data[0] | {id,title,playback_url,iframe_url,status}' sv.json
```
命中：`200` + 数组，元素含 `playback_url`（Cloudflare Stream 的 `.../manifest/video.m3u8`）
与 `iframe_url`，客户子域形如 `customer-xxxxxxxxxxxx.cloudflarestream.com`。

### 3) 兄弟路由对照（决定性：证明是该两条漏挂，而非全站无鉴权）
```bash
for p in notification/ mall/orders/ user/bankCard/ user/usersProfile/; do
  printf '%-22s ' "$p"; curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code}\n' "$H/api/v1/$p"
done
```
期望全部 `401`，正文 `{"code":-1,"msg":"Authentication credentials were not provided.","data":null}`（≈77B）。

### 4) 认证态无关性（排除"令牌恰好有效"）
```bash
curl -sk --noproxy '*' -A "$UA" -H 'Authorization: Bearer artx-invalid-9f3a' \
  "$H/api/v1/webViewConfig/" -o cfg2.json -w '%{http_code} %{size_download}\n'
cmp cfg.json cfg2.json && echo 'byte-identical ⇒ 视图不解析身份'
```
期望仍 `200` 且**逐字节一致**。

### 5) 源站对照（排除 CDN 缓存伪造 200）
```bash
curl -sk --noproxy '*' -H 'Host: <origin-vhost>' "http://<origin-ip>/api/v1/webViewConfig/" -o /dev/null -w '%{http_code} %{size_download}\n'
```
期望同为 `200` 且字节数一致。

## 判据矩阵
| 观察 | 含义 |
|---|---|
| 200 + JSON `code:0` | 未认证放行 |
| 401 `credentials were not provided` | 有鉴权门，该路径被覆盖 |
| 无头 / 无效 Bearer 回同样字节数 | 视图不解析身份（决定性）|
| 源站直连同字节 | 非 CDN 缓存假象 |
| 响应内含 `secret\|key\|token\|password\|appid\|access` | 危害升级，须单独评估 |

## 常见假阴性
- **走代理** → TLS EOF / 响应变形。
- **只测一条路径就下结论**：要同时看兄弟路由的 401 做对照，否则无法区分「白名单式漏配」与「全站无鉴权」。
- **带真令牌测**：会污染结论（无法排除"恰好有效"）；正确做法是**带一个明确无效的 Bearer** 看是否仍回同样内容。
- **只看状态码不看字节**：`data` 是数组还是空壳、条数多少，决定影响面。

## 影响与定级
- 配置面：把「管理员重置口令是否需要 TOTP」这一全局安全策略开关直接告诉未认证访问者；
  并交出带短链 token 的跳转地址、客服/官方群二维码地址、APP 分发地址（可用于仿冒/钓鱼与资产扩线）。
- 内容面：一次性交出运营方视频素材库的访问入口清单（客户子域 + 全部对象 id / m3u8 / iframe）。
- **未升 high 的理由**：字段正则扫描 `secret|key|token|password|appid|access` 零命中，
  无凭据、无个人数据、无可直接落库的写能力；属"本该公开但过度公开"。
- 仍要报的理由：同前缀 12 条兄弟路由匿名 401，唯这两条 200，是明确的鉴权挂载漏配，
  且这两条路由此前未出现在任何端点表中（从 `/js/app.<hash>.js` 静态提取才发现）。

## 修复
把这两条视图显式挂 `IsAuthenticated`（或按需返回最小字段集）；
配置接口拆分「公开渲染配置」与「安全策略/内部资产」，后者一律鉴权。