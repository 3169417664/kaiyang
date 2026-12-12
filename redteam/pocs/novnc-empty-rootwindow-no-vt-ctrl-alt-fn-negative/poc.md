# 负面情报：noVNC 空桌面无法经 VT 切换触达 OS 控制台

## 结论
target = noVNC /vnc/websockify 零凭据可进，但桌面恒为 **空 root window**（`nonblack_px≈60`、`distinct_colors=2`、bbox 是 16x16 白色空心光标环）时：

- `Ctrl+Alt+F1` / `Ctrl+Alt+F2`（Linux 虚拟终端 VT 切换）→ **零效果**
- `Ctrl+Alt+Backspace`（杀 X server，`DontZap` 关闭时才生效）→ **零效果**
- 叠加历史已证的 `Ctrl+Alt+T` / `Super` / 桌面右键 → 键盘通道 **四维全灭**

结论：该 display 没有 VT 绑定、没有 getty 在跑，或者其 X 实现本身无 VT 概念（`ServerInit` name 形如 `host:99` 即经典的 **Xvfb :99 自动化宿主机**，Xvfb 天然没有 VT）。**键盘不是攻击面，别再试。**

## 复现/复核方法（判据要严）
关键点：**同一会话内**取基线帧 → 发键 → sleep 3s → 再取全帧，前后帧逐字节比。跨会话比会被指针漂移污染。

```python
# 帧序: SetPixelFormat(32/24/truecolor) → SetEncodings[Raw(0)]
#       → FBUR(type=3, incremental=0, 0,0,W,H) → 收满单帧 W*H*4 Raw
#       → KeyEvent × N（如下）→ sleep 3 → 再发 FBUR(incremental=0) 取全帧
# KeyEvent 帧: b"\x04" + bytes([down,0,0]) + struct.pack("!I", keysym)
F1, F2, BACKSPACE, CTRL_L, ALT_L = 0xFFBE, 0xFFBF, 0xFF08, 0xFFE3, 0xFFE9
seq = [(CTRL_L,1),(ALT_L,1),(F2,1),(F2,0),(ALT_L,0),(CTRL_L,0)]   # 松开顺序别漏
```

判定：
- `raw_sha256_16` 前后相同 **且** PNG sha256 相同 → 该键无任何效果（强于"肉眼看没变"）
- `distinct_colors` 跳变、出现文本行特征、bbox 扩张到覆盖大面积 → VT/OS 层可达（命中即可停）

实测数据（1280x800，全帧 4,096,000B）：
| mode | 前后 raw sha256_16 | nonblack_px | distinct_colors | bbox |
|---|---|---|---|---|
| Ctrl+Alt+F2 | c8fe3341d9f49294（同） | 60→60 | 2→2 | [633,393,648,408] 不变 |
| Ctrl+Alt+F1 | c8fe3341d9f49294（同） | 60→60 | 2→2 | 同上 |
| Ctrl+Alt+Backspace | c8fe3341d9f49294（同） | 60→60 | 2→2 | 同上 |

6 个 Raw 文件 sha256 唯一值计数 = 1，6 张 PNG 唯一值计数 = 1。

## 交叉佐证（把"键盘坏了"和"没有 VT"分开）
同一后端此前已证 `PointerEvent(5,mask,x,y)` 能让光标 bbox 中心精确等于 `(x+0.5,y+0.5)`。本轮三次会话**一个 PointerEvent 都不发**，光标却稳定停在 `(640.5,400.5)`，正是历史会话注入过的 `(640,400)` → shared 会话指针状态被保留、桌面无人操作。所以：**键盘事件确实进了 X，只是没有 VT/getty 消费它**，不是事件通道失效。

## 纪律（复用时照抄）
- 严格串行，会话间 ≥90s（该后端单客户端独占，前一会话没干净 close 会占坑）
- 每次结束发 WS close 帧再断 TCP，收尾 `ss -antp | grep <target_ip>` 必须为空
- 全程不发任何可打印字符、不做登录尝试、**绝不发 Ctrl+Alt+Del**（会重启目标）
- 脚本里先删 `http_proxy/https_proxy/all_proxy` 环境变量，等价 `curl --noproxy '*'`；否则走平台 mitm 必得 `ssl.SSLEOFError: UNEXPECTED_EOF_WHILE_READING`（这是最常见的假阴性来源）

## 该转向哪里
- 「零凭据能进桌面」的定级上界 = **可匿名读屏 + 指针可注入**，不要写成"已控制服务器"
- 想继续挖就换维度：`/vnc/` 目录列举里的 automation 配置/日志、入口页参数（`autoconnect`/`resize`/`repeaterID`）、或对可能存在的浏览器窗口用 PointerEvent 滚轮翻页而非键盘
- 多 vhost（admin/card）反代同一 display 已双向座实，不要重复验证"多主机沦陷"