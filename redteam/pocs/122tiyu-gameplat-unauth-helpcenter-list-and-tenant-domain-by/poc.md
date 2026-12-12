# 122体育/gameplat 多租户 SaaS 未授权端点：helpCenter 账号泄露 + byType 后端域名清单

## 结论摘要

同一套 gameplat 多租户体育 SaaS（前端 122体育 系）上，两个 `/api/*` 端点缺少鉴权：
- `/api/helpCenter/list`：未授权返回全站帮助中心配置（约 59KB），`createBy`/`updateBy` 字段带出平台级/运营账号。
- `/api/tenant/domain/byType/{type}`：未授权按类型**明文**返回该租户全部后端 API 域名（含 IP:非标端口）。

价值：直接产出「后台账号字典」+「后端面资产清单」，把后续爆破/横向的侦察成本降到 0。

## 前置条件

- 目标为 gameplat/122体育 系多租户 SaaS（Spring Boot，接口前缀 `/api/`）。
- 目标后端端口可达（实测为 `:5177`，同集群镜像 `:5099`）。
- 无需任何账号、Cookie、Authorization、token。
- 若本机配置了 HTTP 代理，必须 `--noproxy '*'`，否则可能拿到代理页造成假 200。

## 步骤 1：未授权读帮助中心（泄露平台/运营账号）

```bash
curl -sk -w '\n%{http_code} %{size_download}\n' \
  "https://<HOST>:<PORT>/api/helpCenter/list"
```

实测回显（脱敏）：

```
HTTP/2 200
content-type: application/json
content-length: 59212
{"code":0,"message":"操作成功","data":[{"id":51,"title":"关于我们","createBy":"<账号A>","updateBy":"<账号B>", ...}, ...]}
```

判据：
- HTTP 200 且响应约 5.9 万字节（远大于普通列表接口）；
- `code == 0`，`data` 为数组，元素内出现 `createBy` / `updateBy`；
- 对 `data[].createBy`、`data[].updateBy` 去重即得运营账号集合（实测共 4 个 createBy 账号 + 1 个 updateBy 账号）。这些是**平台级/跨租户**账号，不是普通租户用户。

## 步骤 2：按类型枚举后端 API 域名（明文）

```bash
for t in api_domain agent_domain admin_domain manage_domain h5_domain pc_domain; do
  echo "== $t"
  curl -sk "https://<HOST>:<PORT>/api/tenant/domain/byType/$t"
  echo
done
```

实测回显（域名/IP 已脱敏）：

```
HTTP/2 200
{"code":0,"data":["https://<rnd1>.<domain1>:51255","https://<rnd2>.<domain2>:51255","https://<domain3>","https://<IP>:8457", ...]}
```

判据与解读：
- `code == 0` 且 `data` 为 URL 字符串数组 → 端点无鉴权，直接可用；
- 数组长度即该租户该类型的域名数量（实测 `api_domain` 返回 12 条，全部是后端 API 域名/端口）；
- 端口非 443/80（如 `:51255`、`:8457`）说明这些是**绕过前置 nginx 的后端直连入口**，通常无 WAF/限速，优先打；
- `agent_domain` 等返回 `{"code":0,"data":[]}` 不是失败，而是「该类型未配置」——本例说明后台没有独立域名，后台入口与前端同源（`/static/agent/`）。

## 步骤 3：把泄露结果转成攻击输入

1. 账号侧：步骤 1 的 createBy/updateBy 去重后作为用户名，对同源 `/static/agent/` 后台登录做**小字典定向**弱口令（真实运营账号 + 少量常见口令，避免大字典触发风控）。
2. 资产侧：步骤 2 的 `host:port` 逐个直连，指纹识别后端框架/管理面；非标端口往往直接暴露 Spring Boot Actuator 或内部管理接口。
3. 关联：同产品 `/api/tenant/setting/getPersonalCenter` 可跨租户读取运营账号与配置（见知识库同产品条目），可交叉验证账号身份。

## 与同类条目的关系

- 本条的 `byType` 端点得到**明文**域名清单；同产品的 `/api/tenant/domain/list` 返回同一份数据的 AES-OFB 密文（密钥为产品级常量）。
- `/api/helpCenter/list` 在既有 gameplat 条目里只是作为「附带信息面」被一句话提及（createBy），本条给出了完整响应体积、字段结构与账号去重结论，可直接照抄判据。

## 失败时的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| 403 / 404 | 版本不含该路由，或被前置网关拦截 | 换镜像端口（5177↔5099）重试；先 `GET /api/version` 确认版本 |
| 502 / 空 body | 后端未启动，只有 nginx | 继续扫同 IP 其它非标端口 |
| 返回 HTML 首页 | 命中了 CDN/前端缓存 | 直连 IP:端口，不要用域名 |
| 返回 base64 密文 | 打到了 `domain/list`（AES-OFB） | 改用 `byType` 取明文 |
| size 明显偏小 | 用了 HEAD/-I，或租户为空 | 用 GET 完整请求；换租户实例 |