# Whale.io / WhalePartners 联盟栈：多 vhost 根目录 /web.config 匿名可读

## 结论
TrafficManager v26.099 联盟追踪/联盟后台栈的 IIS 站点把根目录部署配置 `/web.config`
当普通静态文件返回，零认证可读（200 `application/octet-stream`，678B / 713B）。
泄露的是应用路由实现，不是凭据：

| vhost | 大小 | 泄露内容 |
|---|---|---|
| offers.whale.io | 678B | 短链规则 `RewriteUserFriendlyURL1`：`^([^/]+)/?$` → `shortlink.php?code={R:1}` |
| dashboard.whalepartners.io（5.196.45.229） | 713B | 前端控制器重写 `.*` → `index.php/{R:0}`；`requestLimits maxQueryString="10000" maxUrl="10000"` |
| offers / smart / banners / dashboard.whale.io | 678B | 同短链重写规则（同 finding#22305 观测） |

未包含 DB 连接串 / APP_SECRET → 低危配置遗留。

## 复现（全程无 Cookie / 无认证头）
```bash
# A) offers.whale.io —— 短链规则
curl -sk --noproxy '*' -D - https://offers.whale.io/web.config -A 'Mozilla/5.0'
# B) dashboard.whalepartners.io —— 前端控制器 + requestLimits
curl -sk --noproxy '*' -D - https://dashboard.whalepartners.io/web.config -A 'Mozilla/5.0'
```

A 实际响应（2026-11-11）：
```
HTTP/2 200
content-type: application/octet-stream
content-length: 678
etag: "64623456-2a6"
```
```xml
<?xml version="1.0" encoding="UTF-8"?>
<configuration>
  <system.webServer>
    <rewrite>
      <rules>
        <rule name="RewriteUserFriendlyURL1" stopProcessing="true">
          <match url="^([^/]+)/?$" />
          <conditions>
            <add input="{REQUEST_FILENAME}" matchType="IsFile" negate="true" />
            <add input="{REQUEST_FILENAME}" matchType="IsDirectory" negate="true" />
          </conditions>
          <action type="Rewrite" url="shortlink.php?code={R:1}" />
        </rule>
      </rules>
    </rewrite>
  </system.webServer>
</configuration>
```

B 实际响应（2026-11-11，ffuf 2.3.0 dir-common-10769 同批枚举发现）：
```
HTTP/2 200
content-type: application/octet-stream
content-length: 713
etag: "68d1704d-2c9"
last-modified: Mon, 22 Sep 2025 15:50:37 GMT
```
```xml
<configuration><system.webServer><rewrite><rules>
  <rule name="Rewrite" stopProcessing="true">
    <match url=".*" />
    <conditions logicalGrouping="MatchAll">
      <add input="{REQUEST_FILENAME}" matchType="IsFile" negate="true" />
      <add input="{REQUEST_FILENAME}" matchType="IsDirectory" negate="true" />
    </conditions>
    <action type="Rewrite" url="index.php/{R:0}" />
  </rule>
</rules></rewrite>
<security><requestFiltering>
  <requestLimits maxQueryString="10000" maxUrl="10000" />
</requestFiltering></security></system.webServer></configuration>
```

## 阴性对照
```
GET https://dashboard.whalepartners.io/.env            -> 404 "No route found"（应用路由 404）
GET https://offers.whale.io/custom/                    -> 403（nginx 548B Forbidden，目录存在禁 listing）
GET https://offers.whale.io/*.php                      -> nginx 404（PHP 不经静态层）
GET https://<VHOST>/web.configx                        -> 404/403（证明非通配软 200）
```

## 判据
- 200 + `content-type: application/octet-stream` + 正文以 `<configuration><system.webServer><rewrite>` 开头即成立。
- 必做阴性对照（`/web.configx`）；若同样 200 同长度则是通配软 200，本结论不成立。
- dashboard 侧注意 404 语义：路径被 `.*` 重写到 `index.php/{R:0}`，所以
  `404 No route found` 是**应用层**基线，不等于「文件不存在」——判别文件是否存在要看
  content-type（静态文件是 octet-stream，应用页是 text/html）。

## 可推导的后续测试面（未验证，仅入口）
- `shortlink.php?code=<INPUT>`：code 取自 `^([^/]+)/?$` 的路径段，测开放重定向 / SSRF /
  参数注入 / 短码遍历（rewrite 会重编码，payload 别带裸 `? & #`）。
- dashboard 侧应用为前端控制器：所有非文件路径落到 `index.php`，路由前缀需按应用实际入口枚举。
- `maxQueryString=maxUrl=10000`：超长参数会被 IIS 404.15/404.14 直接拒，先控长度再判 WAF。
- `/custom/`、`/images/`：403 存在但禁 listing → 用文件名爆破，不做目录列举。

## 局限
仅泄露路由实现与内部脚本名，未直接导致数据获取或控制；不能据此声称资金面可达。
