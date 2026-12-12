# 秋风发卡系 System/config 跨 app 前缀副本清单（已确认 4/4）

同一套 ThinkPHP 后端挂了多个 app 前缀，`System/config`（adminApi 侧叫 `System/config`）由**路由白名单**放行，
所以每个前缀都独立暴露一份：

| # | 入口 | KB/证据 | 备注 |
|---|---|---|---|
| 1 | `POST /shopApi/System/config` | KB#27304 | 第三个副本（当时口径） |
| 2 | `POST /adminApi/System/config` | KB#27246 | 响应 code=200 口径，另含菜单树 |
| 3 | `POST /index/Api/systemConfig` | KB#27415 | 必须带 `Accept: application/json`，否则回 2511B 静态「温馨提示」页 |
| 4 | `POST /merchantApi/system/config` | 本条（finding 3418 合并） | code=1 口径，2174B |

## 一行判据

```bash
curl -sS -k -4 --noproxy '*' -X POST \
  -H 'Content-Type: application/json' -H 'Accept: application/json' \
  -d '{}' "https://<target>/merchantApi/system/config" \
  -w '\n[http=%{http_code} len=%{size_download}]\n'
# 期望：200 / 2174B / {"code":1,"msg":"success","data":{...11 个顶层键...}}
```

## 返回结构（merchantApi 副本，11 个顶层键）

`system`(host/domain/shop_domain) · `website`(title/app_name/logo/favicon/description/keywords/site_status/copy_right/icp_number/icp_cert) ·
`kefu`(qq/weixin/mobile/qrcode) · `register`(invite_code_get_url/is_need_invite_code/open/register_type/verify/is_need_email_verify/is_allow_delete) ·
`auth`(auth_status/auth_force/auth_option/auth_price/scene_status) · `source` · `mp` · `pay` · `invite`(open_mode/spread_rate) · `nav` · `js`

## 实测判据三态（必须做对照，否则分不清「白名单放行」与「全站缺鉴权」）

| 探测 | 期望 |
|---|---|
| `POST /merchantApi/system/config` `{}` | 200 / 2174B / code=1 |
| 任一真实业务读接口（goodsCardStorage/list、order/list、wallet/info…） | 200 / **66B** / `{"code":401,"msg":"请先登录！"}`，去 `time` 后 md5 全等 |
| 随机控制器 `/merchantApi/ZzNotExist9x/zzNoAct9x` | **404 / 2308B / text/html**，md5=6746386d5dbe76613c7f484954488d49 |

## 换通道也过不去（本批已试，无需重复）

- `GET` 代替 `POST`：仍 401 / 66B
- 先 `GET /shop/<任一店铺>` 拿匿名 `PHPSESSID` 再带 Cookie：仍 401 / 66B
  （对照 KB#27334：adminApi 的 `admin_login_path` 路径闸门能被任意 C 端会话抹平，**merchantApi 不吃这一套**，
   两套鉴权不同，别把 admin 的经验直接套过来）

## 判门基线口径

- 未注册控制器 = 框架层 **404/2308B** text/html（nginx+ThinkPHP 兜底页）
- 已注册但无会话 = **HTTP 200** + body `code:401` + 66B（注意 HTTP 状态码是 200，只看状态码会把 401 读成 200）
- 放行 = body `code:1`（merchantApi/shopApi/index 口径）或 `code:200`（adminApi 口径）

## 影响与边界

泄露运营主体（鼎优信（济南市）网络科技有限公司）、鲁ICP备2024108001号、增值电信业务证 鲁B2-20241576、
注册与认证策略（is_need_invite_code=1 / register_type=email / is_need_email_verify=1 / auth_force=1）、
邀请分润 spread_rate=0.6、外部邀请落地页 `fe.dtyuedan.cn`、插件 JS 外链 `/plugin/Fengzeropop/static/<base64>.js`。
**不含**密钥/口令/商户号/订单/凭证字段 ⇒ 定 low。

## 复用提示

拿到任何一个新前缀（如 `/agentApi`、`/supplierApi`）先试这一发；前缀名可从 SPA 的 `import.meta` 或 `apiUrl` 常量里 grep。