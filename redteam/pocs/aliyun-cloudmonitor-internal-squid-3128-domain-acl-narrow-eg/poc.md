# 阿里云云监控内网 Squid 3128：匿名可用但仅窄口白名单（实测负面）

> 结论先说：**这台代理免认证可用，但只能访问精确目的域名白名单，不能跨段、绕不过 ACL、不带来任何新增权限。**
> 只有当「立足点主机自己完全不能出网」且「需要打云监控/OSS 官方域」时才有价值，否则不要登记隧道、不要计入突破分。

## 0. 资产画像

| 项 | 值 |
|---|---|
| 入口 | `http://100.100.27.15:3128` |
| 反解 / 别名 | `shcmsproxy.aliyun.com` |
| 后端 | Squid/5.6，4 节点集群，`X-Cache` 名分别带 216/217/222/223 |
| 部署 | 100.64/10 段 VIP（VPC 内），公网不可路由；非互联网暴露面 |
| 认证 | 无（无需 Proxy-Authorization） |
| ACL 形态 | 精确目的域名白名单 + CONNECT 仅 443 |
| 配置佐证 | 目标机 `/usr/local/cloudmonitor/local_data/logs/argusagent.log`（云监控 agent 自用出网代理） |

## 1. 前置条件

- 能从 VPC 内（如已控的 ECS 立足点）到达 `100.100.27.15:3128`；
- 目标机有 `curl`；
- 无凭据要求。

## 2. 复现命令

```bash
P=http://100.100.27.15:3128

# ① 证明代理活着：白名单内的目的域
curl -sS -m5 -x $P -D - -o /dev/null \
  http://cms-cloudmonitor.aliyun.com/agent/heartbeat
# 期望：HTTP/1.1 200，Via: 1.1 cms-agent-...(squid/5.6)
# 回 8863B 的 gson 解析错误 JSON ⇒ 请求确实到了 CMS 后端

# ② 直连 vs 代理对照（决定性判据）
curl -sS -m5 -D - -o /dev/null http://100.100.100.200/latest/meta-data/instance-id      # 直连 → 200/22B
curl -sS -m5 -x $P -D - http://100.100.100.200/latest/meta-data/instance-id -o /dev/null  # 代理 → 403
# 403 响应带 X-Squid-Error: ERR_ACCESS_DENIED 0 ⇒ Squid 自己拒的，不是目标不可达

# ③ 跨段（RFC1918）目的
curl -sS -m5 -x $P -D - http://172.24.63.253/ -o /dev/null
# 403 ERR_ACCESS_DENIED ⇒ 不能当跨段跳板

# ④ 端口范围：必须逐个打，禁止外推
for port in 21 22 25 80 443 8080 3128 3306 6379 9000; do
  printf '%-5s ' "$port"
  curl -sS -m5 -x $P -o /dev/null -D - \
    "https://cms-cloudmonitor.aliyun.com:$port/" 2>&1 | head -1
done
# 实测：仅 443 → "HTTP/1.1 200 Connection established"
#       其余全部 403 ERR_ACCESS_DENIED
```

## 3. 实测判定表

| 目的 | 经代理结果 | 判读 |
|---|---|---|
| `cms-cloudmonitor.aliyun.com`（80/443） | 200 / 301，Via: squid/5.6 | 白名单内，代理确实在工作 |
| `cms-cloudmonitor.aliyun.com:22` | CONNECT 403 | 端口不放行 |
| `metrichub-cms-cn-hangzhou.aliyuncs.com` | CONNECT 隧道建立 | 白名单内 |
| `metrichub-cms-cn-shanghai.aliyuncs.com` | CONNECT 隧道建立 | 白名单内 |
| `oss-cn-hangzhou.aliyuncs.com` | CONNECT 隧道建立 | 白名单内（**原 finding 漏记**） |
| `metrichub-cn-shanghai.aliyun.com`（解析到 100.100.192.130） | 403 | 不在白名单 |
| `oss-cn-shanghai / oss-cn-beijing / ecs / ram / sls / vpc .aliyuncs.com` | 403 | 不在白名单 |
| `axt.aliyun.com` | 403 | 不在白名单 |
| `172.24.x.x`、`192.168.144.x`、`100.100.x.x`、任意 IP 字面量 | 403 | 不可跨段 |

> **对原 finding 的两处修正**（以复测为准）：
> 1. 「CONNECT 端口不限」**不成立** —— 10 端口矩阵只有 443 通；原结论由 22/8080 单点推断而来，未能复现。
> 2. 白名单还包含 `oss-cn-hangzhou.aliyuncs.com`，原条目未记录。

## 4. ACL 绕过穷尽（全部失败）

| 尝试 | 结果 |
|---|---|
| `squid-internal-mgr/info`、`/acl`（cache manager 泄露） | 403 |
| CONNECT 目标写成 `host@IP` / `host:port@IP` | 403 |
| 目标串加 `#`、空格、结尾点（`host.`） | 403 / 400 |
| 直接 CONNECT IP 字面量 | 403 |
| GET 请求里 URL-host 与 `Host:` 头互换 | 403，或按 URL host 判定 |
| 换端口绕（80/8080/22/…） | 403 |

结论：ACL 是 **dstdomain 精确匹配**并叠加 CONNECT 端口限制，没有可用的解析/归一化差异。

## 5. CVE 适用性（未利用，勿据此报高危）

版本命中：CVE-2026-61642（TE 请求走私）、CVE-2023-46846（HTTP/1.1+ICAP 走私）、CVE-2025-62168（错误处理泄露）、CVE-2022-41317（cache manager 泄露）、CVE-2024-45802（ESI）、CVE-2023-5824（缓存 DoS）。

判死理由：本场景是「客户端直连 Squid」，**无前置代理、无共享缓存、无 ICAP/ESI 迹象**；走私类漏洞需要的「Squid 位于另一台代理之后」前提不成立；manager 面已被 ACL 拒；未做破坏性 DoS。
⇒ 只有拿到 `squid.conf` 明示存在 `icap_service` / `esi` / 前置层时才重新评估。

## 6. 高频误判（本次踩到的）

1. **把后端 200 当成代理无限制**：`/agent/heartbeat` 返回 8863B 的 gson 报错也算 200，只说明「请求到了后端」，不代表能访问其他目的。
2. **把 Squid 的 403 当目标不可达**：必须看 `X-Squid-Error: ERR_ACCESS_DENIED`；`ERR_CONNECT_FAIL`/503 才是「放行但目标无服务」。
3. **单端口成功 → 外推端口范围**：一定要逐端口打矩阵。
4. **只看代理侧不看直连侧**：本案例立足点直连元数据本来就是 200，代理 403，两者一比即知代理零增量。
5. **把 VPC 内 VIP 当互联网暴露面**：100.64/10 不可公网路由，风险评级只能是 low。

## 7. 价值判定与修复建议

- 可利用性：**无**（不登记会话/隧道）。仅两个边缘用途：a) 立足点完全不能出网时，经它打云监控 heartbeat 制造噪声；b) 经它拉 `oss-cn-hangzhou` 的对象。
- 修复（写报告用）：
  1. 3128 增加来源网段白名单 + Proxy 认证；
  2. Squid 升级至 7.6+；
  3. 白名单移除 `oss-cn-hangzhou.aliyuncs.com` 等非必需目的，并对 CONNECT 端口做严格限制；
  4. 建议改为 agent 侧只走 HTTPS 443 的固定域名，禁用通用正向代理模式。

## 8. 相关条目

- 知识库 id=132「开放代理『穿内网』真伪判定法」：公网边界 Squid 的端口白名单 + SNI 对照；本条是内网 VIP 的**域名白名单**变体，判据互补（那条讲「能不能穿到内网服务」，本条讲「能不能出网」）。
