# gameplat/122体育 未授权域名端点：三态鉴权对照 + byType 空值语义

> 本条只记**复核方法与判读修正**，端点本体与解密脚本见 kb#559 / kb#566 / kb#572 / kb#576，勿重复建条。

## 1. 要解决的问题

`/api/tenant/domain/byType/{type}`（明文）与 `/api/tenant/domain/list`（AES 密文）在本产品上长期处于零鉴权状态，但复用者常犯两个错：

1. 只看"匿名返回了数据"就断言"无鉴权"——其实有些网关会放行匿名但要求某个自定义头，结论会被高估；
2. 看到 `byType/admin_domain` 返回 `data:[]` 就断言"该租户没有后台"——与实测矛盾，会直接放弃真实后台入口。

## 2. 三态鉴权对照（把"无鉴权"钉死）

同一路由、同一天、同一台主机，只改 Authorization 头跑三次，比 body 的 sha256：

```bash
HOST=<后端域名或 IP:端口>

for mode in anon token emptybearer; do
  case $mode in
    anon)        H=() ;;
    token)       H=(-H "Authorization: Bearer <合法会员token>") ;;
    emptybearer) H=(-H "Authorization: Bearer") ;;
  esac
  printf '%-12s ' "$mode"
  curl -sk --noproxy '*' "${H[@]}" \
    "https://$HOST/api/tenant/domain/byType/api_domain" | sha256sum
done
```

实测（脱敏）：

```
anon         <sha256-A>   # 12 条 api_domain 明文
token        <sha256-A>
emptybearer  <sha256-A>
```

**判据**：三次 body 字节级一致且都是 `{"code":0,"message":"操作成功","data":[...],"succeed":true}`（本例 SZ=463）→ 该路由上不存在任何鉴权中间件。

**注意三种非结论**：

- anon 401 / token 200 → 只是"会员可读"，不是无鉴权；
- anon 200 / emptybearer 401 → 中间件把空头判为非法凭据，实质仍是无鉴权，但结论要写明这一差异；
- 只测一台主机 → 只能说"该实例无鉴权"；要写"全集群"必须逐台复跑（本例 4 台：1 个前端域名 + 3 个 :51668，三态均一致）。

## 3. byType 全类型枚举与正确判读

```bash
for t in api_domain admin_domain manage_domain operator_domain agent_domain pc_domain h5_domain \
         landing_page_domain backend_domain chat_domain cs_domain pay_domain oss_domain \
         internal_domain jump_domain; do
  printf '%-22s ' "$t"
  curl -sk --noproxy '*' "https://$HOST/api/tenant/domain/byType/$t"; echo
done
```

实测形态：

```
api_domain    {"code":0,"message":"操作成功","data":["https://<rnd>.<domain>:51255", ... 12 条 ...],"succeed":true}   # SZ≈463
admin_domain  {"code":0,"message":"操作成功","data":[],"succeed":true}                                              # SZ=60
... 其余 20+ 类型同样 data:[] ...
```

两层结论：

1. **任意 type 都返回 `code:0` 而不是 404/401** → 请求确实进了业务层且身份未校验，这是无鉴权的旁证；
2. **`data:[]` 的语义只是"该类型在租户域表中未配置"**，不是"不存在该入口"。

### 3.1 反证：admin_domain 为空但后台确实存在

同一租户 `GET /api/activity/list` 的活动富文本 `explainHtml` 中，实测出现过：

```
https://admin.<运营域>/operator/...
```

即**真实运营后台地址来自运营内容配置，而不是域表字段**。所以流程必须是：

```bash
curl -sk --noproxy '*' "https://$HOST/api/activity/list" -o act.json
grep -oE 'https?://[^"\\ ]+' act.json | sort -u | grep -Ei 'admin|operator|manage|agent'
```

否则会因为 `admin_domain=[]` 而误判"无后台"，白白放弃入口。

## 4. domain/list 与 byType 的关系（只列要点）

- `byType/api_domain` = **明文**版，免解密，优先用；
- `domain/list` = 同一份配置的 AES-128-CBC / ZeroPadding 密文，key/iv 为产品级常量（见 kb#566），解出内容比 byType 更全：多出 `chat_api_domain`（`cn<license>-gameplat-chat-server.cn<license>.svc.cluster.local:9291`，K8s 内部 Service 名）、`log_domain`、`cs_address`；
- 明文结构里这些字段是 `{"normal":[...]}` 字典，**不是裸数组**，解析时别直接 `for x in data["api_domain"]`。

## 5. 影响

- 零凭据拿到该租户完整后端 API 入口清单（含 `:51255` / `:8457` / `:51668` 等非标端口直连面，绕过前置 nginx 的 WAF 与限速）；
- 拿到内部 K8s Service 命名规律（`cn<license>-<service>.cn<license>.svc.cluster.local`），在拿到 SSRF 或容器立足点后可直接解析；
- 反向确认域表配置面的边界，避免把"域表为空"误读成"资产不存在"。

## 6. 失败时的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| anon 401 / 403 | 该实例被单独加固或有网关 | 换同 license 的另一台镜像；或改用 activity/list 等其它未授权端点 |
| 任意 type 都 404 | 版本不含该路由 | 先 `GET /api/version` 定版（`5.3.0-RELEASE` 实测存在） |
| 200 但 body 首字节 `<` | 命中 SPA/CDN 或代理页 | 直连 IP:端口，加 `--noproxy '*'` |
| 三态 sha256 不一致 | 响应含时间戳/随机数 | 比对剔除易变字段后的 JSON，或比较 `data` 的排序后哈希 |
| domain/list 解出乱码 | padding 用错或密文截断 | 本产品为 ZeroPadding（非 PKCS7）；重新取完整 body |
| byType 全空就判"无后台" | 误读 `data:[]` | 去 activity/list 的 `explainHtml` 里 grep `admin|operator` 再下结论 |