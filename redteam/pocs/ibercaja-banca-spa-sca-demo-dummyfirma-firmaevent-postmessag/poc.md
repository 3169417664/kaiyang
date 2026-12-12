# Ibercaja banca-digital SPA —— SCA 演示件暴露（dummyfirma / firmaevent）

## 结论一句话
生产网银 SPA 目录下公开挂着 5 个 SCA 签名演示页，其中 `/setting/dummyfirma` 泄露一次签名所需的 token + operationId，
`/setting/firmaevent/` 未鉴权把任意 query 参数反射进同源 `postMessage`。属交付面残留（security misconfig / info leak），
**不是**服务端 SCA 绕过。

## 前置条件
- `banca.ibercaja.es` 公网可达，无需账号、Cookie、Token。
- 出口要求：直连常被 Imperva B16 拦（403 + incident 页），需带浏览器指纹（curl_cffi impersonate=chrome）并优先西班牙住宅出口。
- 无破坏性操作，只发 GET。

## 步骤 1：演示件存在性与硬编码参数
```http
GET /omnicanalidad/canales/banca-digital-spa/v1/setting/dummyfirma HTTP/1.1
Host: banca.ibercaja.es
User-Agent: <chrome>
Accept: text/html
```
回显（2026-11-09 实测）：`HTTP/1.1 200 OK`，`Content-Type: text/html`，2202 字节，正文为 PIN2 输入框 + 按钮：
```html
<button onclick="window.location.href='https://banca.ibercaja.es/setting/firmaevent/?token=b82bfae6<REDACTED>896963&operationid=b6939349-383b-4f2a-8b6d-c150d7bfc4d4&errorCode=&errorText='">firmar</button>
```
判据：200 + 正文是独立小页面（不是 SPA 的 index.html 回退），且出现 `firmaevent/?token=`。

其余演示页（均 200、无需会话、无需 Cookie）：
| 路径 | 大小 |
|---|---|
| `.../v1/setting/dummyconvivencia` | 820 B |
| `.../v1/setting/dummychangepassword` | 10956 B |
| `.../v1/setting/dummychangepin2` | 4431 B |
| `.../v1/setting/dummyforgottenpin2` | 4522 B |

## 步骤 2：反射页无鉴权 / 无来源校验
```http
GET /setting/firmaevent/?token=deadbeef&operationid=b6939349-383b-4f2a-8b6d-c150d7bfc4d4&errorCode=&errorText= HTTP/1.1
Host: banca.ibercaja.es
```
回显：`200 OK`，205 字节：
```html
<script type="text/javascript">window.parent.postMessage({event_id:'Firma',token:'deadbeef',operationId:'b6939349-383b-4f2a-8b6d-c150d7bfc4d4', errorCode:'', errorText: '', segundoFactor: ''},'*')</script>
```
对照：不带任何 query 也返回 200 / 161 字节，`token:''`、`operationId:''` ⇒ 没有会话绑定、没有 operationId 合法性校验、没有 Referer/Origin 校验。

## 判据汇总
1. 演示页 200 且正文含 `firmaevent/?token=` → 生产暴露演示件 + 硬编码签名参数。
2. `token=deadbeef` 被原样写进 postMessage → 反射成立。
3. 空 query 仍 200 → 无校验，可任意构造 `event_id:'Firma'` 消息。

## 为什么值得记
- 该页与 SPA 同源（`banca.ibercaja.es`），而 FirmaCoreService 的校验条件形如 `apiUrl.includes(origin)`，
  同源页面天然满足 → 反射页是现成的“同源 Firma 事件发生器”。
- 页面里那次签名的 token/operationId 是固定的，可作为打 `/emailContacto/*/finalizar` 等改绑/交易链路的现成素材（未验证）。

## 边界 / 未证实（不要夸大）
- `?demo=demo` 分支只在浏览器本地 mock 全部响应，不发真实后端请求，所以**不构成服务端 SCA 绕过**。
- 固定 token 是否被真实业务接口接受：未验证。
- 反射页要生效需有人能把该 iframe 装进 SPA（当前未发现注入点），单独打开无父窗口受害者。

## 修复建议
生产构建剔除 `setting/dummy*` 与 `firmaevent`；若必须保留，移到独立域并加鉴权、校验 operationId 与 Origin，
postMessage 目标 origin 白名单化（禁止 `'*'`）。

## 采集记录
- 时间：2026-11-09 02:20–02:30（GMT+8），task#7
- 出口：region-ES 西班牙住宅（sg.arxlabs.io:443）+ curl_cffi impersonate=chrome
- 原始响应：`/opt/artex/data/tasks/7/i10856/setting_dummyfirma.html`、`setting_dummyconvivencia.html` 等