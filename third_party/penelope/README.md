# penelope（第三方，GPL-3.0）

本目录是 [penelope](https://github.com/brightio/penelope) 0.21.0 的单文件副本，
供 KAIYANG 的「反弹 shell handler」（`reverse_listen`）在目标回连后接管会话。

## 为什么内置

`reverse_listen` 需要平台侧有一个能接受反弹 shell、自动升级 PTY、并把会话交给
MCP 查询/控制的进程。penelope 正好做这件事；不内置的话用户得自己找版本、放到
`data/tools/`，而**版本差异会直接导致功能不可用**（0.21 只有 Unix socket MCP，
更早的实验版本才有 `--mcp-host/--mcp-port` 的 HTTP MCP）。

## 来源与许可

- 上游：<https://github.com/brightio/penelope>，版本 0.21.0
- 许可：GNU General Public License v3.0（文件头保留原始版权与许可声明）
- 本仓库未修改该文件；如需替换，覆盖本文件即可，或用环境变量
  `KAIYANG_PENELOPE_PATH` 指向其它副本。

KAIYANG 自身以 AGPL-3.0 发布；此处按「聚合分发」将 GPL-3.0 的独立程序与平台
一起打包，源码即本文件，随仓库与发布包一并提供。

## 运行要求

- Linux/macOS + Python 3（仅标准库）
- 依赖伪终端：KAIYANG 用 `script(1)` 为它分配 pty（util-linux 自带）
- 监听默认只绑 `127.0.0.1`；目标直连回连时需在 `reverse_listen` 里显式传
  `iface=0.0.0.0` 或网卡 IP
