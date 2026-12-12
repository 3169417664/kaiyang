# 判定流程（拿到泄露的 UNLEASH_URL + UNLEASH_API_KEY 后）

1. 解析服务主机：
   ```bash
   dig +short @8.8.8.8 A <unleash-host>
   dig @8.8.8.8 NS <父域>            # 看是否公共委派
   curl -s "https://crt.sh/?q=%25.<父域>&output=json"        # 无证书=无公网 TLS 暴露
   curl -s "https://api.certspotter.com/v1/issuances?domain=<父域>&include_subdomains=true"
   ```
2. 测试已知 Azure Application Gateway / Front Door 源站是否按 Host 路由该主机：
   ```bash
   curl -sk --resolve <unleash-host>:443:<AGW_IP> https://<unleash-host>/api/frontend -o /dev/null -w '%{http_code} %{size_download}\n'
   curl -sk -H "Host: <unleash-host>" https://<FD_ENDPOINT>/api/frontend -o /dev/null -w '%{http_code} %{size_download}\n'
   echo | openssl s_client -connect <AGW_IP>:443 -servername <unleash-host> 2>/dev/null | openssl x509 -noout -subject -ext subjectAltName
   ```
   - AGW 默认 404/179B 且证书回落为通配符证书 => 无该 vhost listener。
   - FD 返回自定义 404 大页面且正常 Host 有差异 => FD 未配置该域名。
3. 查同主体公网是否有 Unleash 代理/Edge：unleash/featureflags/flags/toggles/rollout `.example.com` 全量 DNS 探测；对可达 Web 主机带 token 打 `/api/frontend`、`/api/client/features`（注意 SPA catch-all 的 index 长度要与真实响应区分）。
4. 若服务在内网：唯一外网利用路径是 SSRF/内网 foothold。token 用法：
   ```bash
   curl -sk -H "Authorization: <project>:<env>.<hash>" https://<unleash-host>/api/frontend
   ```
   成功返回 `{"toggles":[...]}`；401/403 表示 token 失效或作用域不符。

# 结论口径
- frontend/client token 泄露 = 配置读取面，不是管理权限；写操作需 admin token（/api/admin/*）。
- 服务无公网解析且无 SSRF 时，定级 info-leak，记录“需内网/VPN 前置条件”，不要继续外网硬打。