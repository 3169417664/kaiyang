## 现象
经 mihomo（127.0.0.1:17890）CONNECT 隧道做端口应用层复核时，CONNECT 回 `HTTP/1.1 200 Connection established` 后，目标数据（banner 型如 SSH/MySQL greeting，或 HTTP 响应）并非立即返回：上游建连+转发延迟 ≈2.5-3s。读窗口 <3s 时**连 github.com:22 的 SSH banner 都收不到**，呈现与"端口关闭"完全相同的零字节假阴性。

## 实测时序（2026-11-03, go-baijia 任务）
- wait=2.0s → len=0（假阴性）
- wait=4.0s → len=18 `SSH-2.0-036a8ab9`，且整个 probe elapsed=6.8s ⇒ banner 在 CONNECT 后 ~2.8s 到达
- 同通道对照组（wait≥3s）五组全通：github.com:22→SSH banner；db4free.net:3306→MariaDB greeting；目标:3306→MySQL greeting；example.com:80→200；目标:888→nginx 403

## 判据
1. 探测脚本读窗口一律 ≥4s（被动 banner 读 4s、HTTP GET 读 ≥7s），CONNECT 超时 ≥6s
2. 判零字节=关闭之前，必须先跑对照组钉通道：github.com:22（banner 型）+ 任一已知真开的 HTTP 端口（GET 型）+ 目标自身已知真开端口做阳性对照
3. 对照全通 + 目标端口全零 ⇒ 目标侧 DROP/未监听，可判关闭
4. 对照也零 ⇒ 通道问题（节点切换/瞬态故障窗口），不得对目标下任何结论；mihomo 存在数分钟级瞬态故障窗口，恢复后同通道全通
5. `Proxy-Connection: Keep-Alive` 头有无不影响结果（A/B 实测等价）

## 坑
窗口设 1.5s/2.5s 的批量扫描结果全废：81 端口全"零字节"，重跑（窗口 4s/7s）后仍是全零才是真阴性。两轮全零形态一致时阴性才可信。