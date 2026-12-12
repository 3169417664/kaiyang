# Bunny CDN 拉取区透传 S3 原始 403 → IAM ARN / 云账号 ID / 桶名泄露

## 一、指纹（为什么值得看这个响应头）

```
Server: BunnyCDN-LA1-852          # 任意 POP 都行，LA1/907/912/953 均实测出现
CDN-PullZone: 1742075             # 拉取区 ID
CDN-RequestPullSuccess: True
CDN-RequestPullCode: 403          # 回源状态码被显式回显
```

- `CDN-RequestPullSuccess: True` + `CDN-RequestPullCode: 4xx` = CDN 成功拿到了源站响应，只是源站自己报错。
- 若正文还是 `Content-Type: application/xml` 的 AWS `<Error>` 报文，而不是 Bunny 自己的 HTML 错误页，说明**错误体透传**成立。
- 反向情况：如果 CDN 配了自定义错误页 / 错误改写，正文会变成 HTML 或纯文本，此时本条不成立。

## 二、前置条件

- 无需任何凭据、Cookie、Token。
- 能直连该 CDN 域名（预发域一般不在内网白名单里）。
- 站点结构：**CDN（拉取区）→ 私有 S3 桶**，且桶策略不允许匿名读、CDN 回源用的是 IAM 用户而非预签名 URL。

## 三、复现步骤

### 步骤 1｜用随机不存在的键强制回源

```bash
curl.exe -s -k --noproxy "*" -D - \
  "https://<CDN_HOST>/zz-no-such-prefix/zzzz.png"
```

实测响应（2026-11-05 00:42 UTC，Windows 执行机直连）：

```
HTTP/1.1 403 Forbidden
Server: BunnyCDN-LA1-852
CDN-PullZone: 1742075
CDN-RequestPullSuccess: True
CDN-RequestPullCode: 403
Content-Type: application/xml
x-amz-request-id: JG5A7F1GSEPZ4WKV

<?xml version="1.0" encoding="UTF-8"?>
<Error><Code>AccessDenied</Code><Message>User: arn:aws:iam::018127618291:user/-robot-s3-desktop-packages-staging-cdn is not authorized to perform: s3:ListBucket on resource: "arn:aws:s3:::tradingview-desktop-packages-staging" because no identity-based policy allows the s3:ListBucket action</Message><RequestId>JG5A7F1GSEPZ4WKV</RequestId><HostId>yc5jPgdrsyrtKtyW62hOwtMRy3VLrJyk6ROJNEDBnCZ0+21Ao4sNONDskwS5gIGoKU/xNZ+aqODWlVRmVRuyzZh8fgllXWRP</HostId></Error>
```

一次请求即泄露三类信息：

| 泄露项 | 来源字段 | 用途 |
|---|---|---|
| 云账号 ID `018127618291` | `arn:aws:iam::<账号>:user/...` | AWS 账号维度口令喷洒、云资产测绘 |
| CDN 回源机器身份 `-robot-s3-desktop-packages-staging-cdn` | 同上 | 命名规则 `-robot-s3-<业务>-<环境>-cdn` → 猜测同账号其它 robot 用户 |
| 源站桶名 `tradingview-desktop-packages-staging` | `arn:aws:s3:::<桶>` | 桶名已确认，可直接按名字探区域/策略 |

### 步骤 2｜用真实存在的对象键复现（排除「只有坏键才泄露」）

```bash
curl.exe -s -k --noproxy "*" -o /dev/null -w "%{http_code} %{size_download}\n" \
  "https://<CDN_HOST>/snapshots/0/001AFYtc.png"
# => 403 499
```

同一个 499B 报文，说明该拉取区对真实键也不做匿名放行，泄露与键是否存在无关。

稳定性：在 3 个不同边缘节点（BunnyCDN-LA1-852/912/953）与 10 个不同路径（含真实生产键、随机键）上稳定复现，正文仅 `RequestId` / `HostId` 变化。

### 步骤 3｜交叉验证桶是否存在、在哪个区、是否真的禁读

```bash
# 先打 us-east-1 端点，通常 301 并带 x-amz-bucket-region
curl.exe -s -k --noproxy "*" -D - "https://<bucket>.s3.amazonaws.com/?list-type=2&max-keys=100"

# 换到实际区域端点
curl.exe -s -k --noproxy "*" "https://<bucket>.s3.<region>.amazonaws.com/?list-type=2&max-keys=100"
```

实测：

```
HTTP/1.1 403 Forbidden
Content-Type: application/xml
<Error><Code>AccessDenied</Code><Message>Access Denied</Message><RequestId>9HEHPXH9FRW7QMBS</RequestId></Error>
```

`?policy`、`?acl`、`?cors` 同为 403 → 桶存在、完全私有，**本条危害到信息泄露为止，不含数据读取**。

## 四、判据（三条同时成立才落结论）

1. 响应头出现 `CDN-RequestPullCode: 403` 且 `CDN-RequestPullSuccess: True`；
2. 正文是 AWS S3 原生 `<Error>` XML，`Message` 里同时含 `arn:aws:iam::` 与 `arn:aws:s3:::`；
3. 换路径 / 换边缘节点复现，只有 `RequestId`/`HostId` 变化（说明不是单点缓存残留）。

可选第四条：直接打 `s3.amazonaws.com` 的桶端点，返回 `AccessDenied` 而非 `NoSuchBucket`，证明桶名真实。

## 五、失败时的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| 超时 / 526 / 连到奇怪地址 | 本机 DNS 被劫持成 fake-IP（198.18.x），或走了本机代理 | `--noproxy "*"`；必要时先 DoH 取真实 A 再 `--resolve host:443:ip` |
| 403 但正文是 HTML 或纯文本 | CDN 配了自定义错误页 / 错误体改写 | 本条不成立，转到其它面 |
| 200 或 404 `NoSuchKey` | 桶允许匿名读，或回源用预签名 URL | 不是本条；但匿名读本身可能更严重，另行评估 |
| `Code>PermanentRedirect` / 301 | 桶不在默认区域 | 读 `x-amz-bucket-region`，换 `<region>` 端点 |
| `Code>InvalidAccessKeyId` 或含 AK 明文 | CDN 回源用的密钥失效/错配，错误体可能带更多细节 | 仍按本条处理，但注意不要扩散密钥材料 |
| 打根路径没反应 | 根路径被 CDN 缓存规则/静态路由直接 404 | 换带扩展名的随机深路径，如 `/zz/zzzz.png` |

## 六、后续可利用方向（不越界）

- 用 `-robot-*` 命名规则 + 业务关键词，定向猜同账号其它桶（`<业务>-<env>-<purpose>`）；生产与预发往往只差 `-staging` 后缀。
- 账号 ID 可作为 AWS 账号维度口令喷洒 / 云资产测绘的稳定锚点。
- 桶名已确认时只做只读的存在性与策略探测；**不要**对桶做字典化列举，全部 403 只会刷日志。

## 七、实测证据（staging）

- 2026-11-05 00:42 UTC，从 Windows 执行机 `curl.exe --noproxy "*"` 直连；原始响应头与 499B 正文本地留存（`hdr_tvd.txt` / `body_tvd_listbucket.xml`），批量对照日志 `s2.log`。
- 三边缘节点 × 十路径复现；`s3.us-west-2` 端点 403 AccessDenied 交叉验证。

## 八、生产主机同样成立 + 无键存在性 oracle（2026-11-06，finding 1023）

同一云账号 `018127618291` 下的**生产**拉取区同样透传，回源 IAM 用户与桶名仅去掉 `-staging` 后缀：

```http
GET /latest.json HTTP/1.1
Host: tvd-packages.tradingview.com
User-Agent: <UA>
Accept: */*

HTTP/1.1 403 Forbidden
Content-Type: application/xml
<?xml version="1.0" encoding="UTF-8"?>
<Error><Code>AccessDenied</Code><Message>User: arn:aws:iam::018127618291:user/-robot-s3-desktop-packages-cdn is not authorized to perform: s3:ListBucket on resource: "arn:aws:s3:::tradingview-desktop-packages" because no identity-based policy allows the s3:ListBucket action</Message><RequestId>PWEBPWTB3EAG3YGV</RequestId><HostId>...</HostId></Error>
```

响应头指纹：`Server: BunnyCDN-LA1-907`、`CDN-PullZone: 1741621`（staging 为 1742075），同主机 `GET /` → 403 / 2334B —— 证明是 Bunny 拉取区回源并透传源站错误体，而非 CDN 自身错误页。

结论：账号 ID / IAM 用户 / 桶名三项与 staging 一致（仅环境后缀不同），生产侧确认受影响。

### 关键负面结论：没有键存在性 oracle

`/zz-no-such-key-12345.bin`、`/latest.json`、`/index.json`、`/packages`、`/userpics/1.png` 五条路径的响应体**除 `RequestId` / `HostId` 外逐字相同**，全部是 ListBucket AccessDenied：

- 不存在 `NoSuchKey`（说明没有 GetObject 放行分支）；
- 也没有「存在键 403 / 不存在键 404」的分叉。

因此**不能**借该 CDN 枚举桶内对象，危害边界就是三项标识信息泄露；不要对它做字典化列举（全部同构 403，只刷日志）。

### 反向证伪条件

若 `/latest.json` 返回 `404 NoSuchKey`、或返回 HTML 兜底页、或 `Message` 中不含 IAM ARN / 桶名，则本条不成立。本次两种否定形态均未出现。