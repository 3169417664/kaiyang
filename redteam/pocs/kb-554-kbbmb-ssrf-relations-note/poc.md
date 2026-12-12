# KbBmb downloadUrl 未认证 SSRF（kb 554）与同产品其他条目的边界

同产品既有条目（均为「需登录 / 需 XHR 头的 RPC」或「其它漏洞类」），与 554 不重复：

- **542** 弱口令 admin/12345678 登录 com.nyy.Remoting（`/UhuoBmb/Manager`、`/KbBmb/Manager`）→ 强调「入口鉴权」可用。
- **544** com.nyy.Remoting 架构识别的实现法：Manager 单入口 + `X-Requested-With: XMLHttpRequest` + 出金链路判据。
- **546** 后台 RPC 越权泄露 upass 哈希（需 542 的会话）。
- **549** `/UhuoBmb/downloadQRCodeShop.jsp` 未授权出图（同类**未授权**，但不是 SSRF，是信息生成）。
- **551** `/KbBmb/excelDownLoad.jsp` sid 水平越权（需会话）。
- **554（本条）** `/KbBmb/downloadUrl?dataComnyydownload=` **零鉴权 SSRF**：不登录、不要 XHR 头，服务端代取任意 http/https 并原样回传。
- **566** 同利用点的另一表述（com.nyy.Remoting 系 /KbBmb/downloadUrl + 按耗时测活），复用优先看 554。
- **567** Java SSRF 通用边界速判清单（context），与具体产品解耦。

## 使用顺序建议
1) 先按 542 拿会话跑 544 的接口枚举，判断是否出金链路。
2) 同时并行打 554（不需要会话，可与 542/549 并行）；若 554 读到 `ram/security-credentials/` 有角色名 → 请求 `<role>` 取 STS，再升格到云侧。

## 坑位
- `/KbBmb/downloadUrl` 不需要 `X-Requested-With`，**不要**按 544 的规则给它加 XHR 头去试，容易误以为「必须登录」。
- 它只支持 http/https；`file://` → 500。
- RAM 角色目录 200 但 0 字节 = 未绑角色，SSRF 不能换云 AK（本次即此情况），不要当漏洞失败。

## 2026-11-03 实测阴性清单（finding_id=12 补充，别再重复尝试）
| 路线 | 结果 | 含义 |
|---|---|---|
| gopher / file / ftp / dict / jar / ldap | 500 | 协议白名单仅 http/https，打不了 Redis/MySQL/本地文件 |
| URL 内嵌 \r\n 或裸 HTTP 报文 | 500 MalformedURLException | 不能 CRLF 注入 / 走私 / 伪造 Host |
| 向 downloadUrl 目标投递 POST | 405 | 固定 GET，不能打内部上传/RPC 接口 |
| `PUT /docs/putpwn.jsp/` | 405 | Tomcat PUT 任意写（CVE-2017-12617）不成立 |
| `:9`(关) vs `:9080`(开) | 均 200 / 0B | 状态码不能判端口，只能按耗时（活 ~0.3s，不通 ~3.2s） |
| 内网 18 个候选 :8080 | 全 3.27s 超时 | 该网段无可达业务，别继续盲扫 |
| `/manager/html|status|text/list` | 200 / 0B | 被容器 Basic 认证拦截，无 realm 回显 |
| 弱口令会话 vs SSRF 响应 | 仅 SERVERID/SERVERCORSID | SSRF 拿不到业务 JSESSIONID，不能升会话/WebShell |

## 正向价值点（本次闭合）
- 元数据全量：instance-id / hostname / instance-type，RAM、public-keys、user-data 全空。
- 内网拓扑：vpc-id、vpc CIDR、vswitch-id、vswitch CIDR、gateway、private-ipv4s —— 直接给横向测绘坐标。
- **绕过 SLB**：直连公网 IP:8080 打业务页 404，SSRF 打 `127.0.0.1:8080` 同路径 200，证明前端 SLB 后还有独立回源 Tomcat（连同 /docs 默认 app 暴露 → 版本 8.5.69）。