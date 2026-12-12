# thrill 预览环境被动侦察（i2800，零 HTTP 触达）

## 1. 预览环境命名模式（前端 chunk 实锤，/opt/artex/data/tasks/21/i2763/chunks/BJ_6bKvV.js）
```js
yo = () => xo(location.hostname) ? `${location.origin}/api`      // 本地开发/内网(10./192.168./172.16-31./nip.io)→同源 /api 代理
        : bo(location.hostname) ? e                              // 预览环境→构建期烘焙常量
        : `${location.protocol}//${So()}.${location.host}`;      // 生产→api.<当前host>
bo = e => e.endsWith(`.pages.dev`) || e.endsWith(`.fe.tinycos.work`);
So = () => new URL(`https://api.thrill.com`).hostname.split(`.`)[0] || `api`;
```
- 预览分支的 e = DOjZNelB.js 导出 v = `dq = https://api.thrill.com`（生产构建烘焙值）⇒ 预览部署直连生产 API
- 同型分支：快照 host∈*.pages.dev|*.tinycos.work → PUBLIC_GAMES_SNAPSHOT_BASE_URL(=https://games-state.thrill.com)；横幅 → https://banners.tinycos.work
- DOjZNelB.js 烘焙值：PUBLIC_THRILL_ENVIRONMENT=PRODUCTION、PUBLIC_CDN_BASE_URL=https://rushcdn.net、PUBLIC_GAMES_SNAPSHOT_BASE_URL=https://games-state.thrill.com
- 环境枚举（B-y82nzH.js Sentry）：PRODUCTION→"thrill.com"；STAGING→"staging - thrill.com"（staging 前端构建存在，部署主机未定位）

## 2. 主机清单（dig @8.8.8.8/@1.1.1.1，2026-11-14）
| 主机 | 解析 | 归属 |
|---|---|---|
| tinycos.work | A 151.101.1/65/129/193.242；NS carol/jaxson.ns.cloudflare.com；MX smtp.google.com | Fastly + CF DNS + Google Workspace |
| fe.tinycos.work | 无 A；CT *.fe.tinycos.work 2025-11-07 首签、2026-10-08 续期（存活，通配证书⇒具体项目主机 CT 不可枚举） | 预览托管区 |
| banners.tinycos.work | CNAME x.sni.global.fastly.net → 151.101.x.x | Fastly |
| webhooks.tinycos.work | CNAME nginx-webhooks-c7cf3ae6ba953d4a.elb.eu-west-1.amazonaws.com → 54.195.169.169, 52.51.108.168 | 裸 AWS ELB |
| engine-webhooks.tinycos.work | CNAME nginx-engine-f91027b61077ca91.elb.eu-west-1.amazonaws.com → 34.246.159.67, 54.195.4.26 | 裸 AWS ELB |
| url9452.tinycos.work | CNAME click.sendgrid.net → 104.18.33.123, 172.64.154.133 | SendGrid 邮件追踪（Cloudflare） |
| internal.tinycos.work | 无 A；CT *.internal 2026-11-10 续期（4 天前仍活跃） | 内部服务区 |
| test.tinycos.work / grpc.tinycos.work | 无 A；CT *.test/*.grpc 2026-11-04 合并签发 | 测试/gRPC 区 |
| thrill.pages.dev | A 172.66.47.85/172.66.44.171；CT *.thrill.pages.dev 2026-09-20 | Cloudflare Pages 真实项目（分支预览形态 <hash>.thrill.pages.dev） |

## 3. 负面/证伪条件
- crt.sh 经平台 MITM 代理 TLS 中断（两次复现），CT 覆盖由 Cert Spotter 完成（免费档可能漏日志）
- *.fe.tinycos.work 无泛解析（随机 canary NXDOMAIN），12 个猜测名全灭；具体预览主机需 scope 后小字典/源码线索
- thrill.pages.dev 解析≠项目在线，需 HTTP 确认
- "预览直连生产 API"基于生产构建烘焙常量；预览构建若注入不同 PUBLIC_* 则例外（证伪途径：读预览站点 chunk 的 dq 值）

## 4. 联动线索
- SendGrid 追踪域 ⇒ 平台邮件（含 OTP）走 SendGrid，与 #2745 OTP 通道故障线正交
- *.internal.tinycos.work 活跃 ⇒ 2663 服务器权限线候选被动面
- staging 前端构建存在 ⇒ 签名密钥/调试面泄露概率高于生产（#2797 主攻）
完整报告：/opt/artex/data/tasks/21/preview_env_recon_i2800.md