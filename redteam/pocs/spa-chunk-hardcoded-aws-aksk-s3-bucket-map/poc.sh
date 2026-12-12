# 前端 chunk 硬编码 AWS 长期凭据 + S3 桶拓扑（白标 SaaS）

## 1. 泄露原文形态（实测）

```js
function Gg(s){
  var d={region:"ap-southeast-1",
         accessKeyId:"AKIAW3MEEIZRRBT7AS4J",
         secretAccessKey:"<REDACTED>"},
      o=s===Hn.production?"nb-sg-prod-saas-515":"nb-sg-dev-saas-515";
  return Object.assign(Object.assign({},d),{bucket:o})
}
```

同一 chunk 内联的桶域名（节选，实际 18 个，命名规约 `<env>-<用途>-<项目>-saas-515`）：

```
<proj>-prod-saas-515.s3.ap-southeast-1.amazonaws.com
<proj>-dev-saas-515.s3.ap-southeast-1.amazonaws.com
hybird-accesskey-prod-ab-saas-515 / -prod-aa- / -staging- / -dev-saas-515
im-prod-s3-saas-515 / im-s3-staging-saas-515
ab-prod-s3- / ab-prod-v2-s3- / ab-s3- / ab-uat-s3- / aa-prod-s3- / vpn-s3-prod- /
vpn-s3-staging- / newbit-dev-s3- / newbit-staging-s3- / newchain-staging-s3-saas-515
```

另有阿里云 OSS：`*.oss-ap-southeast-1.aliyuncs.com`、`oss.<tenant>.cloud`、`img.<tenant>.com`。

## 2. 复现记录（finding#1032 / task#21）

| 步骤 | 请求 | 回显 |
|---|---|---|
| 入口 | `GET / HTTP/1.1  Host: <HOST>` | 200，HTML 引用 `/assets/entries/entry-client-routing.a1df2c53.js` |
| entry | `GET /assets/entries/entry-client-routing.<hash>.js` | 200，33505B，import 中列出 93 个 chunk（含 `chunk-962fd84f.js`） |
| chunk | `GET /assets/chunks/chunk-962fd84f.js` | 200，255176B，明文 AK/SK + region + 桶分支 |
| STS | boto3 `sts.get_caller_identity()` | 403 `InvalidClientTokenId: The security token included in the request is invalid.` |
| S3 | boto3 `list_buckets()` | 403 `InvalidAccessKeyId: The AWS Access Key Id you provided does not exist in our records.` |
| 18 桶 | 逐个 `ListObjectsV2(max-keys=3)` | 全部 `InvalidAccessKeyId` |
| 匿名 | `GET https://<BUCKET>.s3.ap-southeast-1.amazonaws.com/` | 403 `AllAccessDisabled`，`x-amz-bucket-region: ap-southeast-1` |

## 3. 定性判据

- **泄露面成立**：凭据原文 + 生产/开发/中转桶命名一次请求即得；即便 AK 已废，仍可据此还原存储架构、轮换历史与关联业务线（如 `hybird-accesskey-*` 中转线、`vpn-s3-*` 备份线）。
- **不等于数据泄露**：`InvalidClientTokenId` / `InvalidAccessKeyId` / `AllAccessDisabled` 三者任一出现即说明本轮拿不到对象，严禁在报告里写成"可读取 S3 数据"。
- **后续复查点**：同族站点/其它 chunk/`hybird-accesskey-*` 中转服务常复用同一套命名，凭据轮换后前端未下线说明轮换靠人工 —— 换实例时可再扫一次同一 chunk 路径模式，命中新 AK 的概率不低。

## 4. 修复

1. IAM 删除 `AKIA…` 并按 CloudTrail 审计其历史调用。
2. 前端改后端签发 STS 临时凭据（最小权限、短有效期、前缀限定到单桶目录），长期 AK/SK 不得进 bundle。
3. CI 加 `AKIA[0-9A-Z]{16}`、`secretAccessKey` 静态扫描并阻断发布。
4. 全量 `*-saas-515` 桶启用 Block Public Access；中转/备份线的 `hybird-accesskey-*`、`vpn-s3-*` 一并排查。