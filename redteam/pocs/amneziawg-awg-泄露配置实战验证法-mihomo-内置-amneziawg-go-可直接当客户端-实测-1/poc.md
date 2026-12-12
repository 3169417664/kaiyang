# AmneziaWG 泄露配置的实战验证（含阴性判据）

## 适用条件
- 从 APK / 客户端安装包 / 配置文件中拿到 WireGuard 配置，且配置里带 `Jc / Jmin / Jmax / S1 / S2 / H1..H4` —— 说明是 AmneziaWG（混淆版），不是原生 WireGuard。
- 需要验证"这套预置凭据现在还能不能接入"。

## 工具
mihomo（Meta）内置 `github.com/metacubex/amneziawg-go`，直接支持 `type: wireguard` + `amnezia-wg-option`，不需要编译 wireguard-go/awg 补丁、不需要内核模块。

## 判据
- 阳性：日志出现 `Receiving handshake response` / `Received handshake response`，随后可经 socks5 访问 `Address` 网段内主机。
- 阴性：反复 `Sending handshake initiation` 但 5s 后 `connect failed: context deadline exceeded`，且同时满足 ① 端点 ICMP 可达 ② 本机 UDP 出网正常 → 判为凭据失效或被来源白名单限制。
- 不能用的判据：明文 148B handshake-init 直发 udp 端口无响应 —— awg 混淆下必然如此，不能当成"端口没开"。

## 实测记录（task#168，2026-11-10）
- 目标凭据：122.vip 官方 Android APK `assets/awg.conf`（PrivateKey=yJgp2fSS…、PSK=R4Wau5/…、Endpoint=101.55.59.7:41238、Address=10.8.1.4/32、Jc=3 Jmin=10 Jmax=50 S1=117 S2=103 H1..H4）。
- 结果：AWG 参数全部下发成功、Interface Up、握手发起 ≥6 次无响应；10.8.1.1:80 与 10.8.1.0/24 目标全部 context deadline exceeded。
- 基线：ping 101.55.59.7 = 2/2 收到 rtt 264ms；UDP 到 8.8.8.8:53 收到 65B 应答。
- 结论：该预置密钥在 2026-11-10 已不可用于隧道接入（推断为整包轮换或 Peer 侧来源白名单），凭据泄露的实际影响需按"已失效/需真机网络环境"重新定级，不能直接推导"可绕过回调来源 IP 白名单"。