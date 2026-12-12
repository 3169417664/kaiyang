# PostgreSQL 5432 公网暴露面判定（未强制 hostssl + 无失败认证限速）

## 前置
- 能出网直达 <IP>:5432，无需任何前置凭据/会话
- 工具：nc、nmap、openssl s_client、psql（本机无 psycopg 时可用 psql 做协议层交叉验证）

## Step 0 端口连通性与服务定性
```bash
nc -zv -w5 <IP> 5432
# 期望：Connection to <IP> 5432 port [tcp/postgresql] succeeded!

nmap -sV -Pn -p 5432 --version-intensity 9 <IP>
# 期望：5432/tcp open  postgresql  PostgreSQL DB 9.6.0 or later
```

## Step 1 证书与「默认自签」判定
```bash
openssl s_client -connect <IP>:5432 -starttls postgres -showcerts </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
# 判据：CN/SAN 形如 <host>.<主机商>.net、notAfter 在十年后、与业务域无任何 SAN 关联
#       ⇒ 仍是安装时生成的主机商默认自签证书，第三方可无信任障碍中间人/降级
```
注意：**TLS 可用 != 强制 TLS**，必须做 Step 2。

## Step 2 明文链路是否被接受（本条核心判据）
```bash
PGPASSWORD=zzzz_not_the_pw_9911 psql \
  "host=<IP> port=5432 user=postgres dbname=postgres sslmode=disable connect_timeout=8" \
  -c "select 1"
# 命中（暴露成立）：psql: error: ... FATAL:  password authentication failed for user "postgres"
#   → 服务端愿意在完全不协商 TLS 的连接上走到口令认证阶段 ⇒ pg_hba.conf 用 host（非 hostssl）
# 未命中（加固到位）：no pg_hba.conf entry for host "..." , SSL off / 连接被直接重置
```

## Step 3 是否存在失败认证限速/封禁
```bash
for i in $(seq 1 8); do
  PGPASSWORD="wrong_$i" psql "host=<IP> port=5432 user=postgres dbname=postgres sslmode=require" -c "select 1" 2>&1 | tail -1
done
# 第 9 次再发一次探针（或原始协议 startup）：
PGPASSWORD=zzzz_not_the_pw_9911 psql "host=<IP> ... sslmode=require" -c "select 1"
# 命中：8 次均为 28P01，第 9 次仍返回到认证层（无 too many connections / 无连接重置 / 延迟不单调上升）
# 反证：出现连接重置、延迟显著上升、too many connections ⇒ 有限速/封禁，本条不成立
```

## 判据汇总
| 现象 | 结论 |
|---|---|
| 5432 公网可达 + 服务确为 PostgreSQL + 明文连接可达认证层 + 连续失败无封禁 | 暴露面成立 |
| pg_hba 有 IP 白名单（RST/超时） | 不成立（但换 2 个出口 IP 交叉复测） |
| sslmode=disable 被拒（no pg_hba ... SSL off） | 已强制 hostssl，加固到位 |
| 错误报文统一 C=28P01 F=auth.c R=auth_failed | 无用户名 oracle，别据此判断用户名存在性 |

## 失败常见原因
1. **把「我这能连」当「全公网能连」**：云安全组可能只放行了当前出口，必须换 1–2 个出口 IP 复测，并对同主机 Web 端口取 200 阳性对照。
2. **把 TLS 可用当强制 TLS**：只有 sslmode=disable 仍走到认证层才算 hostssl 缺失。
3. **默认口令喷射价值有限**：先判定 hostssl/限速缺口再决定投入；本例 15 组默认/域名派生口令（postgres/postgres、postgres/<域名>、<域名>/<域名>、admin/admin、空口令、root/root 等）全部 28P01。
4. 有 WAF/代理时 psql 需直连，否则报错会误导判定。

## 安全验证边界
只做连接层与认证层判定，不尝试数据读取；口令喷射组数受限并全程留证。