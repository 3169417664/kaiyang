# /pbb/rest/WsMigalha 匿名页面元数据/面包屑读取器（复现手册）

## 0. 前置条件
- 目标形态：`/pbb/rest/<Ws服务>/...`（Java + Jersey + WebLogic，Cloudflare 前置）。
- 零账号 / 零 Cookie / 零 Token（JSESSIONID 非必需）。
- 回源侧有速率策略：串行 **≥13s/次**，客户端超时 ≥60s；偶发 `SSL EOF (exit 000)` 按纪律原样重试 1 次。
- 本机有系统代理 / fake-ip 时：`curl --noproxy '*'`，Python `requests.Session().trust_env=False`，否则代理页会造出假 200（本类第一误判来源）。

## 1. 取值来源（urlAmigavel）
- 站点自身公开 sitemap：`GET /menugen/menusBuscaPortal.json`（BB 约 4305 个唯一 amigavel）。
- 或任意已发布页面 URL：去掉域名，把 `/` 替换成 `$`。

  编码示例：`/pbb/sustentabilidade/desenvolvimento-sustentavel/...`
  → `$pbb$sustentabilidade$desenvolvimento-sustentavel$...`

## 2. 单发定性（单节点元数据）
```bash
curl -sk --noproxy '*' --http1.1 -H 'Accept: application/json' \
  'https://<HOST>/pbb/rest/WsMigalha/$pbb$busca'
```
返回 `200 / 251B / application/json`：
```json
[{"codigo":21567,"titulo":"Busca",
  "endereco":"/pbb/s001t009p001,502496,502496,0,1,1,1.bb",
  "migalha":"Busca","amigavel":"/pbb/busca",
  "description":"O que você precisa?","keywords":"areaSite,"}]
```

## 3. 深层路径 → 完整祖先面包屑 + 内部 legacy 装配地址
```bash
curl -sk --noproxy '*' \
  'https://<HOST>/pbb/rest/WsMigalha/$pbb$sustentabilidade$desenvolvimento-sustentavel$desenvolvimento-regional-sustentavel$premissas-e-metodologia'
```
返回 `200 / 2132B`，4 元素数组，逐层 `codigo/titulo/amigavel`，末层：
```json
{"codigo":27630,"titulo":"Premissas e Metodologia",
 "endereco":"https://www.bb.com.br/pbb/s001t006p015,503234,503312,1,1,1,1,b.bb",
 "migalha":"Sustentabilidade / Desenvolvimento Sustentável / Desenvolvimento Regional Sustentável / Premissas e Metodologia"}
```
`endereco` 里的 `s001t0xxp0yy,<n>,<n>,...` 是 CMS 的 site/template/pagina/diretorio 装配码，部分带 `?cdntc=<内容 id>`。

## 4. 阴性对照 / 存在性 oracle
```bash
curl -sk --noproxy '*' 'https://<HOST>/pbb/rest/WsMigalha/$pbb$zzz_artex_7k3q_notexist'
# 200 / 2B  []
# md5 = d751713988987e9331980363e24189ce
```
同一 url 连发两次，响应逐字节相同（确定性），可放心作为存在性判据。

## 5. 边界：只做精确节点查表，不返回子树
```bash
curl ... '/pbb/rest/WsMigalha/$pbb'                 # 200 / 2B  []
curl ... '/pbb/rest/WsMigalha/$pbb$pagina-inicial'  # 200 / 2B  []（sitemap 中该路径存在，其下有数千子节点）
```
⇒ 父节点/目录前缀一律回落空数组，无法用前缀批量拉整站页面树。

## 6. gtm 维度（segmento → 客群映射）
```bash
curl ... '/pbb/rest/WsMigalha/gtm/1/$pbb$busca'
# 200 / 93B  {"segmentoCliente":"Voce","areaSite":"Busca","categoria":"","necessidade":"","modalidade":""}
```
实测 segmento 映射：`1→Voce`、`6→Estilo`、`8→Empresa`、`44→LargeCorporate`。
`areaSite` 只在 url 命中真实节点时回填，否则为空串 —— 说明 url 参数被真实消费（不是死参数）。

## 7. 路由行为
```bash
curl ... '/pbb/rest/WsMigalha//$pbb$busca'   # 404 / 61772B 门户 404 模板
```
handler 只吃单斜杠，双斜杠不落 handler（无 Jersey 路由歧义，不要浪费时间在多斜杠上）。

## 8. 判据汇总
| 现象 | 结论 |
|---|---|
| 200 + JSON 数组、重复请求 md5 相同 | 命中真实节点（元数据/面包屑/装配坐标） |
| 200 + `[]`（2B, md5 d7517139…） | 该 amigavel 未进 CMS 菜单表；不是被拦 |
| 404 + 61772B 门户模板 | 路径拼接错/多余斜杠 |
| exit 000 / 连接中断 | 速率过快，退避 ≥13s |
| 200 但 HTML/挑战页 | 未禁用环境代理，或撞 Cloudflare |

## 9. 影响边界
仅公开页面元数据 + 内部 legacy 装配坐标（site/template/pagina/diretorio、cdntc）的匿名低成本枚举，外加页面存在性 oracle。
未取得未发布内容、客户数据、内部主机或任何权限升级 → 低危信息暴露，不得据此断言目标其他能力可用。