# FastAdmin /api/common/init 匿名返回上传与存储完整配置

## 1. 适用面

FastAdmin（ThinkPHP 5 后台框架）系站点。`/api/common/init` 是前端上传组件（uploader）的初始化接口，
正常语义是按 `version` 参数返回站点侧配置。常见缺陷形态：该 action 被排除在鉴权中间件之外，
匿名即可读取 `uploaddata`（上传接口 / CDN / 落盘模板 / 类型白名单 / 容量 / 存储驱动）。

## 2. 前置条件

- 零账号、零 Cookie、零 token、零签名。
- Host 必须落在目标 nginx `server_name` 白名单（本例 `www.<domain>` / `<domain>` / `a.<domain>`）；
  http 与 https 均可。直连源站 IP 时必须手工带 `-H "Host: ..."`。
- 若经显式 HTTP 代理网关，URL 里的域必须与目标 Host 一致，且加 `--proxytunnel`，
  否则网关会按 URL 重写 Host → 恒为拦截页/业务页 = 假阴性。

## 3. 复现步骤

### 0) 基线：不带参数，建立字节对照

```
GET /api/common/init HTTP/1.1
Host: www.zheyke.com
User-Agent: <浏览器 UA>
```

```
HTTP/1.1 200 OK
Content-Type: application/json; charset=utf-8

{"code":0,"msg":"未知参数","time":"1794540705","data":null}     ← 63B
```

### 1) 主判定：version 为真值

```
GET /api/common/init?version=1 HTTP/1.1
Host: www.zheyke.com
User-Agent: <浏览器 UA>
```

```
HTTP/1.1 200 OK
Content-Type: application/json; charset=utf-8

{"code":1,"msg":"","time":"1794540729","data":{"citydata":null,"versiondata":null,"uploaddata":{"uploadurl":"http://www.zheyke.com/api/common/upload","cdnurl":"http://www.zheyke.com","savekey":"/uploads/{year}{mon}{day}/{filemd5}{.suffix}","maxsize":"10mb","mimetype":"jpg,png,bmp,jpeg,gif,webp,zip,rar,wav,mp4,mp3,webm","multiple":false,"chunking":false,"chunksize":2097152,"fullmode":false,"thumbstyle":"","bucket":"local","multipart":[],"storage":"local"},"coverdata":null}}
```
← 487B。判据：`data.uploaddata` 非空且含 `uploadurl` + `savekey`。

### 2) 真假分叉（决定性，必须做）

同一 URL、同一通道、同一会话连续发，前后各插一条基线作对照：

| 输入 | 响应 | 结论 |
|---|---|---|
| 不带 version | 200 / 63B `{"code":0,"msg":"未知参数"}` | 基线 |
| `version=0`、`version=%20`（空格）、`version=1&version=0` | 200 / 63B | 不触发 |
| `version=1`、`=2`、`=true`、`=-1`、`=index`、`=all`、`=default`、`=base`、`=1.0` | 200 / 487B | 触发 |

→ `version` 是「非空且不为 0」的布尔开关；`1&version=0` 回落说明 HPP 取最后一个值，符合 PHP 语义，
可排除统一拦截层/兜底页伪造。

### 3) 非预期对照：证明鉴权闸门存在、只有 init 放行

同一 Host 下逐个发：

```
GET /api/common/upload        → 401 / 71B {"code":401,"msg":"请登录后操作"}
GET /api/common/city          → 401 / 71B
GET /api/common/area          → 401 / 71B
GET /api/common/getcity       → 401 / 71B
GET /api/common/attachment    → 401 / 71B
GET /api/common/profile       → 401 / 71B
GET /api/common/zzrand244abc  → 401 / 71B   ← 随机 action，排除「通配 200」
```

只有 `/api/common/init` 在匿名态返回 200 业务数据，其余全部 401 → 单点漏鉴权。

### 4) 两条独立通道交叉验证（避免单通道伪影）

```
# 通道 A：直连源站 + Host 头
curl -sS --noproxy '*' -A "$UA" -H 'Host: www.zheyke.com' \
  'http://<ORIGIN_IP>/api/common/init?version=1' -w '\n[%{http_code} %{size_download}B]\n'

# 通道 B：经平台代理用域名
curl -sS -A "$UA" 'https://www.zheyke.com/api/common/init?version=1' \
  -w '\n[%{http_code} %{size_download}B]\n'
```

两条通道除 `time` 与 URL 协议串（http/https）外应逐字一致。

## 4. 参数面（同批封盘，全部回落 63B「未知参数」）

- `type=site/config/upload/cdn/mail/version`、`name=site/config`、`key=site`、
  `group=site/basis/upload/mail/cdn/config/system`、`config=site`、`ajax=1`、`get=site`
- `city/cityid/city_id/areacode/region/province/areaid`、`cover/coverid/cover_id`、
  `template/theme/thumb`、`file/id/uid/init/config/api/site/sitename/site_name/info/base/basic/system/sys/app/appname/title/logo/beian/icp/kefu/tel/copyright`
- `versiondata/citydata/coverdata`、`type=config&name=site`、`type=site&name=site`、`city[]=1`

→ `citydata` / `versiondata` / `coverdata` 三项在任何参数组合下恒为 `null`：本站未启用城市选择器与
版本检查，**因此取不到 FastAdmin 精确版本号**，不要据此猜 CVE 区间。

## 5. 影响判定（不夸大）

泄露的是站点自身配置，不是凭据。直接价值：

1. `savekey=/uploads/{year}{mon}{day}/{filemd5}{.suffix}` 可精确预测任意上传文件的落地 URL
   （与历史上从上传行为反推的落盘模板吻合，这里是首次从应用配置侧坐实）；
2. `mimetype` 白名单为 `jpg,png,bmp,jpeg,gif,webp,zip,rar,wav,mp4,mp3,webm`，不含 php/phtml/svg
   → 可据此放弃「改后缀直传脚本」方向（需另找解析链或上传绕过）；
3. `bucket=storage=local` 且 `cdnurl` 指向主站自身 → 未接 OSS/CDN，上传与回读全部落在源站磁盘，
   若后续拿到写权限，文件在同源可直接访问；
4. 未取到 `admins_url`、未取到精确版本 → 不足以定 high。

故定 **medium**：非预期配置泄露，需要与上传/文件写入面联动才有升级空间。

## 6. 常见失败原因（按出现频率）

| 现象 | 原因 |
|---|---|
| 只有 63B「未知参数」 | 漏了 `version` 参数，或 `version=0`/空串/空格 |
| 403 / 宝塔「网站防火墙」页 / nginx 默认站点页 | Host 不在 `server_name` 白名单，命中 default_server |
| 直连源站能复现、走代理不能（或反之） | 代理网关按 URL 重写 Host；需 `--proxytunnel` 或用域名直连 |
| 所有 action（含 init）都 401 | 该实例已加固（init 纳入鉴权），本条不成立 |
| 487B 但 `uploaddata` 为 null | 该实例上传组件未配置/被裁剪，仍属放行但无信息量 |
| 响应里 `time` 每次不同 | 正常时间戳，不影响判定，比对时排除该字段 |

## 7. 证伪条件

1. `?version=1` 与不带参数响应体除 `time` 外完全同构（都 63B）→ 不成立；
2. 去掉 `Host` 或换成随机不存在 action 仍返回同一份 487B → 是统一兜底页/通配路由，不是 init 特有；
3. 携带任意失效 token 时 `uploaddata` 与匿名一致但匿名态为 null → 可能是「登录后才下发」，不成立；
4. 同控制器其它 action 也全部匿名 200 → 属整控制器免鉴权，应改按更宽的面单独定级。