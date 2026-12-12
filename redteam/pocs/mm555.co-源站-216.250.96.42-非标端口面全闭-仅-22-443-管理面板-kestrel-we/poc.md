# mm555 源站 216.250.96.42 非标端口面阴性收口（仅 22/443）

> 来源：task#23 / finding_id=632（verdict=verified、status=confirmed），2026-11-16 13:0x–13:2xZ
> 执行机：/opt/artex/data/tasks/23/i3640（Linux，python3 + curl）
> 出口：柬埔寨住宅 SOCKS —— socks4://202.84.76.190:5678（AS24441）、socks4://202.178.114.61:4145、socks5://203.189.152.79:1080
> 目标：216.250.96.42（8936097313-yyl3 / 5905866590-bl0 / 29931944-frf2 / 43673128-test 同源站族；同族另有机 216.250.97.6）

## 0. 一句话结论

意图：「该机是否有对外非标端口，可绕开 nginx 白名单与 geo/CF 直取管理面（Kestrel 5000/5001、webman 8787、面板 55555/888/8443、DB 1433/3306/6379）」。
结论：**阴性 —— 只有 22(OpenSSH_8.9p1) 与 443(nginx 业务 vhost) 两个口，其余零监听。不存在直连管理面的旁路。** 与 216.250.97.6 上 55555 的 loopback-only 口径一致。

## 1. 前置条件

1. 一条能过源站 geo 的住宅 SOCKS 出口（非 US 优先）。
2. 清掉执行机平台代理，否则 SOCKS 被二次接管：
   ```
   env -u http_proxy -u https_proxy -u all_proxy ...   # 不要用 --noproxy '*'（那是直连语义）
   ```
3. 按业务面判定时用 `--resolve` 把 vhost 钉到源站 IP，绕过 CF/边缘。

## 2. 步骤 1：阳性对照（必做）

任何「端口拒绝」在没做对照前都不可归因——住宅 SOCKS 可能自己拒绝非 HTTP 端口。

```bash
# 2.1 业务面 443
env -u http_proxy -u https_proxy -u all_proxy curl -k --max-time 20 \
  -x socks4://202.84.76.190:5678 \
  --resolve 8936097313-yyl3.mm555.co:443:216.250.96.42 \
  https://8936097313-yyl3.mm555.co/Member/Login \
  -w '%{http_code} %{size_download}'
# => 200 7024
# 正文：<title>用户登录</title>
```

```bash
# 2.2 非 HTTP 端口 22（证明该代理不限端口）
python3 socksprobe.py 22 443 55555 8787
# => 22 202.84.76.190:5678(socks4) -> OPEN
```

两个对照都成立 ⇒ 出口与目标网络通畅、代理不设端口白名单 ⇒ 后续 `91 rejected` 才能归因到目标侧未监听。

## 3. 步骤 2：逐口 SOCKS4 CONNECT

判定器为手写原始 socket，不依赖第三方库行为：

```python
# 每个端口一次 SOCKS4 CONNECT：0x04 0x01 <port 2B BE> <ip 4B> 0x00
# 读回 8 字节：byte[1] = 返回码
#   90 = request granted        -> 目标侧 OPEN
#   91 = request rejected       -> connect 失败（未监听 / 仅 loopback 绑定）
#   92/93 = identd/未实现
```

```bash
python3 socksprobe2.py 22 443 55555 8787 5000 5001 8443 8080 888 1433 3306 6379
```

实测输出（逐口 1 发，失败零重试，间隔 ≥1.5s）：

| 端口 | 回显 | 判定 |
|---|---|---|
| 22 | code=90，回 `SSH-2.0-OpenSSH_8.9p1` | OPEN（真服务，兼作对照组） |
| 443 | code=90 success 0.51s | OPEN（nginx 业务 vhost） |
| 55555 | code=91 rejected 1.56s | 未监听 |
| 8787 | code=91 rejected 3.59s | 未监听（webman 无旁路） |
| 5000 | code=91 rejected 0.48s | 未监听（无 Kestrel） |
| 5001 | code=91 rejected 0.43s | 未监听 |
| 8443 | code=91 rejected 0.49s | 未监听 |
| 888 | code=91 rejected 0.49s | 未监听（无面板） |
| 1433 | code=91 rejected 0.59s | 未监听 |
| 6379 | code=91 rejected 1.47s | 未监听 |
| 8080 | code=91 rejected **7.7s** | 慢回＝疑似 DROP 过滤，非监听 |
| 3306 | socks5 code=1 general_failure 7.93s | 代理层失败，标 **inferred**，不定音 |

另一路 curl 直证 55555：

```bash
env -u http_proxy -u https_proxy -u all_proxy curl -s -S -v \
  -x socks4://202.84.76.190:5678 --connect-timeout 10 \
  telnet://216.250.96.42:55555
# * Can't complete SOCKS4 connection to 0.0.0.0:0. (91), request rejected or failed.
```

## 4. 判据

- `code=90` + **协议首包**（SSH banner / HTTP 响应头 / MySQL `0x0a` / Redis `+PONG`）才算 OPEN。
- `code=91` 且已有对照组 A 通过 ⇒ 目标侧 connect 失败 ⇒ 未监听或仅 loopback 绑定。
- 连接成功但零字节且超时 ⇒ **不可判定**，不要写 closed。
- 慢回（>7s 才 91）⇒ DROP 过滤或出口抖动，单独标注，不要与「快速 RST 未监听」混为一谈。
- SOCKS5 `general_failure` ⇒ 代理层失败，标 inferred。

## 5. 失败与误判常见原因

- **跳过对照就打** → 把代理策略当成端口关闭（最常见的假阴性）。
- 走域名直连被 CF managed challenge 拦（403）→ 必须 `--resolve` 钉源站 IP。
- SOCKS4 不支持域名解析，`--proxy socks4://` 必须配合 IP；前缀写成 `http://` 会按 HTTP CONNECT 解析而连不上。
- 快速连打多口触发出口风控 → 出现 403/慢回；换出口或拉长间隔。
- 把网关的「CONNECT 200」当端口开放（CliProxy 类长期假成功）→ 一律以协议首包为准。

## 6. 后续动作建议

- 管理面只剩两条腿：443 的 nginx vhost（判 IP 白名单 / 口令 / 验证码）与 22 的 SSH（口令维，注意 banner 8.9p1 的 regreSSHion 修复状态需按发行版修订号判）。
- 同族 216.250.97.6 已同样收口（55555 loopback-only），两机共用同一口径，可互相引用不必重扫。

## 7. 证伪条件

- 换 SOCKS5/TCP 出口后 55555/8787/5000/5001/8443/888 任一返回协议首包 → 该端口真实对外，本条作废。
- 8080 / 3306 若在另一出口稳定回 90 + 首包 → 本条慢回判读需修正。