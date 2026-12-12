# rclone.conf 明文 Cloudflare R2 桶级令牌 —— 真伪判定与作用域边界

## 0. 结论先行

- 泄露点：运营/备份主机的 root-only 配置文件 `/root/.config/rclone/rclone.conf`（约 286B），
  `[r2]` 段明文存放 Cloudflare R2 的 `access_key_id` / `secret_access_key` / `endpoint`。
- 令牌真实存在（签名被接受），但为**桶级作用域**：
  - `ListBuckets` → `403 AccessDenied`
  - `HeadBucket` / `ListObjectsV2` 对候选桶与随机不存在桶 → **一律 403**
  - `rclone lsf r2:` → `403 ListBuckets`
- 未读取任何对象、未写入任何数据。**桶名未证实、可达数据未证实**，影响面仅限
  「云对象存储长期凭据以明文落盘，且可被 root/root 级读取者取用」。

## 1. 泄露点形态（前置条件）

```ini
[r2]
type = s3
provider = Cloudflare
access_key_id = <REDACTED>
secret_access_key = <REDACTED>
endpoint = https://<ACCOUNT_ID>.r2.cloudflarestorage.com
acl = private
no_check_bucket = true
```

要点：

- 文件通常 `-rw------- root root`，需要 root 或 root 级读取权限（如已拿到的
  `collect_root.log` / 备份脚本 dump）。
- `no_check_bucket = true` 是强线索：配置者明知该令牌查不了桶，靠盲写桶名工作，
  佐证「桶级令牌」而非账户级。
- 同一目录/同一主机往往还有 restic 备份脚本、其他 `.env`，是补充桶名的第一手来源。

## 2. 凭据提取

无需解密，rclone 明文存储。取到后**不要**把 secret 原文写进报告/知识库，只留前缀用于对账。

## 3. 有效性验证（SigV4 直连）

### 3.1 boto3（首选）

```python
import boto3
from botocore.config import Config

AK = "<REDACTED>"
SK = "<REDACTED>"
ACCOUNT_ID = "<ACCOUNT_ID>"

s3 = boto3.client(
    "s3",
    endpoint_url=f"https://{ACCOUNT_ID}.r2.cloudflarestorage.com",
    aws_access_key_id=AK,
    aws_secret_access_key=SK,
    region_name="auto",                      # R2 固定 auto
    config=Config(
        signature_version="s3v4",
        s3={"addressing_style": "path"},      # 账户级 endpoint，必须 path-style
        retries={"max_attempts": 1},
        connect_timeout=15,
        read_timeout=30,
    ),
)

print(s3.list_buckets())
```

请求签名 scope 形如：

```
AWS4-HMAC-SHA256 Credential=<AK>/<YYYYMMDD>/auto/s3/aws4_request, ...
```

### 3.2 curl / 手工 SigV4

```
GET / HTTP/1.1
Host: <ACCOUNT_ID>.r2.cloudflarestorage.com
Authorization: AWS4-HMAC-SHA256 Credential=<AK>/<YYYYMMDD>/auto/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=...
x-amz-content-sha256: <空体 sha256>
x-amz-date: <YYYYMMDDTHHMMSSZ>
```

空体 sha256 = `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`。
签名算法与 AWS S3 完全一致，只是 region = `auto`。

## 4. 判据（必须做对照，否则 403 无法归因）

| 实验 | 观察 | 结论 |
|---|---|---|
| 令牌 + `list_buckets()` | `403 AccessDenied` / `<Error><Code>AccessDenied</Code>` | 签名被接受 ⇒ 令牌真实；作用域不足或桶名不对 |
| 令牌 + `head_bucket(<不存在的随机桶>)` | 同样 `403 Forbidden` | R2 无「桶不存在」oracle，不能反推桶名 |
| 令牌 + `head_bucket(<候选桶>)` | 同样 `403` | 无法区分「有桶无权限」与「无此桶」 |
| 令牌 + `list_objects_v2(<候选桶>, MaxKeys=3)` | `403 {"Code":"AccessDenied","Message":"Access Denied"}` | 对象面未打通 |
| （建议补做）错误 secret | 期望 `403 SignatureDoesNotMatch` | 排除「权限不足」误判 |
| （建议补做）错误 AK | 期望 `403 InvalidAccessKeyId` | AK 不存在 |
| （建议补做）`rclone lsf r2:` | `403 ListBuckets` | 与 SDK 行为一致，排除客户端问题 |

核心判读：

- **AccessDenied ≠ 凭据失效**。签名被接受才会走到权限判断；报签名错才是密钥错。
- **403 AccessDenied 同时是「无权限」和「无此桶」的统一响应**，因此候选桶 403
  不能用来验证桶名，也不能用来推翻桶名。

## 5. 推进路线：只剩「桶名」这一个变量

桶级令牌必须命中精确桶名才能读对象。获取桶名的顺序：

1. 同机 rclone 历史：`~/.config/rclone/rclone.conf` 里的 `[remote:path]` 段名、
   `~/.bash_history`、`/var/log`、cron/systemd 里的 `rclone sync/lsf`
2. 备份脚本 / restic 脚本里的 remote 路径：`s3:https://<endpoint>/<bucket>`
3. 同机 `.env` / `*.env` / `docker-compose.yml` / deploy 脚本里的 `BUCKET`、`S3_BUCKET`
4. 备份日志/错误日志里的桶名或 rclone remote 路径
5. 品牌名/项目名字典：`<brand>-backups`、`<brand>`、`<brand>-assets`、`<brand>-static`
6. 拿到确定桶名后：`list_objects_v2(Bucket=<bucket>, MaxKeys=3)`，
   **200 + KeyCount 才是打通**；仍 403 说明该桶不在令牌作用域内。

## 6. 常见失败原因

1. endpoint 写成桶级域名（`<bucket>.<account>.r2.cloudflarestorage.com`）而不是账户级 endpoint。
2. region 没写 `auto`，或用了 `us-east-1`。
3. 用了 virtual-host 寻址（boto3 默认在部分场景会切换），桶名被拼进 Host 导致签名不符。
4. 本机系统代理按 Host 分流，请求落到代理/边缘 → 加 `--noproxy '*'` 或
   `requests` 的 `trust_env=False` 再复测一次再判定。
5. 把 R2 的 403 当成「令牌失效」直接放弃——本类令牌的正确结论是「有效但桶级」。

## 7. 报告规范

- 分开写两件事：**凭据落盘暴露**（已证实） / **对象存储数据可达**（未证实）。
- 只做 GET/HEAD/LIST，不 PUT/DELETE；不尝试覆盖或删除备份。
- 严重度按「凭据暴露面」定，不因令牌存在就升级为「云备份接管」。
