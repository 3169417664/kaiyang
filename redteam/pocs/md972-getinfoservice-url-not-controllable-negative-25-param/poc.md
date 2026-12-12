# 三条否证（2026-11-11, task#196）

## 1) $url 不可控 — 25 参数矩阵
端点 `/actForPhone/getInfoService`，每个候选参数逐一传数组 `param[]=x`：
url, urls, uri, link, host, hostname, domain, api, api_url, service_url, cus_url, kf_url,
install_url, android_url, download_url, platform, agent, version, channel, source,
type, action, method, data, params

结果：25 发全部 HTTP 500 / 34257~34275B，异常恒为
`[8] ErrorException in IndexForPhone.php line 564` / `Array to string conversion`，
源码窗起点恒为 555，trace 内 `getInstallAndroidUrl([], ['platform'=>'harechat','agent'=>'100001'], 'GET')` 首参恒为 `[]`。
⇒ 这些参数名没有一个进入 `$url` 构造，`$url` 保持空数组直接崩在 `curl_setopt(CURLOPT_URL, $url)`。
例外：`domain[]=x` 触发 openresty WAF 403/552B（拦截，非业务响应）。

## 2) 路由形态坑
`GET /actForPhone/getInstallAndroidUrl?...` → **404 / 28704B「模块不存在:actforphone」**。
该方法只存在于 `?s=/api/index_for_phone/getInstallAndroidUrl` 形态（见 kb#760，task#130 在 20.255.185.243:9009 已实测可读 localhost:19928）。
本环境未复测，但这说明：拿 /actForPhone/ 前缀打这个方法是假阴性，不要据此判方法不存在。

## 3) 泄露的 DB 凭据在本机不可达
`fengyun-hexin-database-1.cluster-ro-cx46ieck26bk.ap-east-1.rds.amazonaws.com:3306`
（DNS: 43.199.9.224 / 18.163.162.24）与 `123.56.42.161:3306`，用 /dev/tcp 直连均超时。
⇒ 调试页泄露的 admin / niRHyVNa8DHSCm~AFcaOiF{2J} 与 data_php_user / 132y2wQibZaa 无法从本执行网络直接取用。

## 复算
cd /root/artex/data/tasks/196/i1627_probe && python3 matrix.py "url,urls,uri,link,host,hostname,api,api_url,platform,agent" 972