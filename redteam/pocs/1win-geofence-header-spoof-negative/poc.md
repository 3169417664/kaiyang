# 1win.com 地理围栏绕过的负面结论（勿重复投入）

## 一句话
伪造 `CF-IPCountry` / `X-Forwarded-For` / Cookie / query 改变地理归属这条路在 1win.com 上**不通**：
后端 `/api/web/v1/geo` 的 `ip` 字段由 **TCP 源地址**派生，不信任任何客户端头；且 IPv4 出口被 IP 级硬封、
IPv6 出口能通 API 但业务页仍是应用层 `hard_block`。

## 正确的探测基线（IPv4 会得到全 403 假阴性！）
```bash
# IPv4 出口（本例 83.141.71.57）被 IP 级硬封：连随机不存在路径都 403 13B + x-cut-me-mick
# 必须切 IPv6：
curl -6 --noproxy '*' -A "$ARTEX_UA" \
  --resolve "1win.com:443:[2606:4700::6810:85e5]" \
  https://1win.com/api/web/v1/geo
# → 200 {"ip":"2a01:e5c0:290e::2","region":"FR-IDF","appLocaleId":11}
```

## 决定性反证（证明不是「还没试对头」而是原理不通）
```bash
for src in 2a01:e5c0:290e::2 2a01:e5c0:290e:dd58::101 2a01:e5c0:290e:aa11::5; do
  curl -6 --noproxy '*' --interface $src \
    --resolve "1win.com:443:[2606:4700::6810:85e5]" \
    https://1win.com/api/web/v1/geo; sleep 3
done
# ip 回显精确等于各 --interface 源地址，region 恒 FR-IDF
# ⇒ 服务端读 socket 源地址，任何 HTTP 头都改不了
```

## 已穷举且全部无效的注入面
| 类别 | 取值 |
|---|---|
| CF 头 | `CF-IPCountry: RU/US/BR/CH/MD/XX/T1/A1` |
| 代理链头 | `X-Forwarded-For` / `X-Real-IP` / `True-Client-IP` / `Forwarded` / `Client-IP` / `X-Client-IP` / `X-Originating-IP` / `X-ProxyUser-IP`（均 95.108.213.1） |
| 自定义 geo 头 | `X-Geo-Country: RU` / `X-Country: RU` |
| Cookie | `country=RU` / `geo=RU` / `region=RU` / `locale=ru-RU` / `lang=ru` / `i18n_redirected=ru` / `NEXT_LOCALE=ru` |
| query | `?country=RU` / `?locale=ru-RU` / `?lang=ru` / `?ip=95.108.213.1` |
结果：geo 响应全部与基线**逐字节相同**（61B）；根路径 307 恒为 `/fr-CI`。

## 唯一可控但无安全意义的差异
`Accept-Language` 会改变 locale 落地路径：`ru-RU→/ru`、`pt-BR→/pt`、`de-DE→/de`、`tr-TR→/tr`、`hi-IN→/hi`（纯 i18n 协商）。
但这些路径本身仍 **403**，body 含 `data-entry="403"` 与 `regionalAccessPolicy":{"name":"hard_block","bypassIfAuthenticated":false}`，`country` 恒为 `FR`。

## 两套 403 必须分清
1. **IPv4 IP 级硬封**：13B `403 Forbidden` + 自定义头 `x-cut-me-mick`（base64 内含 3 个 32 位 hex trace id）。讽刺的是**按路径选择性生效**：同一 IP 下 `/api/web/v2/sdui/templates/by-types` 仍 200/432KB、`css-variables` 仍 200/205KB —— 这两个是 IPv4 下少数仍可用入口。
2. **应用层地区硬封（IPv6）**：74–95KB HTML 403，`data-entry="403"`，`hard_block`。

## 附带排除：194.67.193.1 不是源站
- 虽为 `1win.com/www/forum` 的 A 记录落地，但 `--resolve ...:194.67.193.1` 访问 `/cdn-cgi/trace` 返回 200 且含 `colo=FRA / sliver=050-tier1`，响应头 `server: cloudflare` + `cf-ray:...-FRA`；
- 不在 Cloudflare 官方 `ips-v4` 段内；
- 用无关 Host 连接直接失败（code=000）→ 只按 `1win.com` SNI 服务。
⇒ 是 CF 合作/区域边缘节点，**不是可直连源站**，源站直连+伪造头这条打法无落点。

## 下一步该换的维度
不要再试头部/参数伪造地理。可选：① 换**真实非封锁地区出口**（真 RU/独联体 IP）看是否从 hard_block 变业务面；
② 从已 200 的 SDUI 面（`by-types`/`css-variables`/432KB 模板）做静态深挖找内部端点与管理端路由；
③ 针对 `/api/v1/ms-affiliate-links/*`、`/api/translations/v1/*` 等服务端资源类接口做 SSRF/路径穿越语义验证；
④ 关注 IPv4 下 sdui 路径为何能绕过 IP 级封——这个「路径选择性」本身可能意味着路由匹配缺陷。