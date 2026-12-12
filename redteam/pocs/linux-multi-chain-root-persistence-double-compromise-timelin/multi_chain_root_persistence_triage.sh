# Linux 宿主多链 root 持久化排查（只读）

## 0. 与其他条目的关系

- PAM 万能口令模块的单点利用：KB `pam-万能口令模块-pam_verify_auth.so-硬编码-ttloveleon-公网-ssh-任意账号-r`（685）。
- 伪 systemd + gRPC C2 的单链取证：KB `linux-host-implant-forensics-fake-systemd-grpc-c2`（621）。
- Web 面板打进来后写 authorized_keys 的链路：KB `hermes-agent-dashboard-pty-files-cron-persistence-killchain`（629）。
- **本条补的是**：多链并存时的清点顺序、**历史公钥（已删除）审计**、以及如何用时间对齐证明「主机被两次独立失陷」，从而决定这台机还能不能用。

## 1. 适用场景与铁律

- 场景：已拿到任一 root/文件读通道（SSH、WebShell、面板 PTY 均可），要判断这台机是不是还有第三方 root 通道，尤其是不是「已经被人反复打过」。
- 铁律：**只读**。不停服务、不 kill 进程、不连 C2、不改任何文件；先固定证据（命令输出落本地）。
- 先记时间锚点：`date -Is; uptime`，后续所有相对时间都以它为准。
- 结论边界：清单内未发现 ≠ 主机干净；无二进制 hash 基线时无法排除替换型 rootkit。

## 2. 四路清点（一条命令一路，逐条留证）

```bash
# ① PAM：认证栈异常 sufficient 模块
sed -n '1,10p' /etc/pam.d/sshd; grep -RiE 'auth +sufficient' /etc/pam.d/ 2>/dev/null
for f in $(grep -hoE '/?[^ ]*\.so' /etc/pam.d/* | sed 's#^/##; s#^#/#'); do :; done  # 或按下面的候选清单
ls -l /usr/lib64/security /usr/lib/x86_64-linux-gnu/security
for m in /usr/lib64/security/*.so /usr/lib/x86_64-linux-gnu/security/*.so; do
  rpm -qf "$m" >/dev/null 2>&1 || dpkg -S "$m" >/dev/null 2>&1 || echo "! 非包所属: $m"
done
stat -c '%n %s %y' /etc/pam.d/sshd <可疑模块>
rpm -V openssh-server 2>/dev/null   # sshd 配置被改会显示 S.5....T. c

# ② systemd：两个目录 + wants + user unit 全看
for d in /etc/systemd/system /usr/lib/systemd/system /lib/systemd/system; do
  find "$d" -maxdepth 1 -name '*.service' -printf '%TY-%Tm-%Td %TH:%TM  %p\n';
done | sort | tail -25
systemctl list-unit-files --type=service --no-legend | awk '{print $1}' | grep -E '^systemd-'

# ③ authorized_keys：现役键 + 备份键
ssh-keygen -lf /root/.ssh/authorized_keys
ls -la /root/.ssh/; for f in /root/.ssh/*.bak* /root/.ssh/.ak.orig.*; do [ -f "$f" ] && ssh-keygen -lf "$f"; done

# ④ 登录日志：现役键、历史键、口令登录全部拉出来
grep -ahE 'Accepted (publickey|password)' /var/log/secure* /var/log/auth.log* 2>/dev/null | tail -500

# 其他常驻面（顺手做，别宣称穷尽）
cat /etc/ld.so.preload 2>/dev/null; awk -F: '$3==0{print $1}' /etc/passwd
ls -la /etc/cron.d; cat /var/spool/cron/root /etc/crontab 2>/dev/null
systemctl list-timers --all --no-pager; ss -lntup
```

## 3. 历史公钥审计（本条最关键增量）

目标：找出**日志里登录过、但当前 authorized_keys 中已不存在**的公钥指纹。

```bash
# 现役指纹集合
ssh-keygen -lf /root/.ssh/authorized_keys | awk '{print $2}' | sort -u > /tmp/cur.txt
# 日志中出现过的指纹集合（OpenSSH 记录 SHA256:<base64>）
grep -ahoE 'Accepted publickey for [^ ]+ from [0-9.]+[^:]*:.*SHA256:[A-Za-z0-9+/=]+' /var/log/secure* 2>/dev/null \
  | grep -oE 'SHA256:[A-Za-z0-9+/=]+' | sort -u > /tmp/log.txt
comm -23 /tmp/log.txt /tmp/cur.txt        # 只在日志里、不在现役文件 = 历史键
```

对每个历史指纹取证据：

```bash
fp='SHA256:xxxxxxxx'
grep -ah "$fp" /var/log/secure* | head -3
grep -ahc "$fp" /var/log/secure*          # 登录次数
grep -ah "$fp" /var/log/secure* | sed -n '1p;$p'   # 首/末次时间
grep -ahc "$fp" /root/.ssh/authorized_keys         # 应为 0，证明已被删除
```

判据：历史指纹登录次数 ≥1、来源 IP 与现役/后门链不同、且其时间窗与某个后门文件 mtime 相邻 → **这是一次更早的独立失陷**，不是同一次入侵的操作残留。

## 4. 时间对齐：从「一次失陷」判成「多次失陷」

把三类时间放在同一张表里：

| 事件 | 取法 |
|---|---|
| 历史键登录窗口 | 日志首/末条 `Accepted publickey ... from <IP>` |
| 后门文件落盘 | `stat -c '%n %y %z'`（mtime 可伪造，**birth `%z` 更可信**） |
| 服务启动 | `systemctl show <unit> -p ActiveEnterTimestamp` |

本目标实测的对齐结果（可作模板）：

```
10-26 02:58:18–03:02:05  历史键 gR27uod… 从 161.120.186.93 以 root 登录 10 次，随后从 authorized_keys 删除
10-26 02:59:29           PAM 模块 pam_verify_auth.so 落盘（与上一条登录窗口重叠）
11-03 19:19:49–23:21:12  现役键 svc-metrics@aiops 从 138.226.240.241 以 root 登录 109 次
11-03 22:12:11           伪 systemd 二进制落盘；22:17:27 active；ss 见 → 138.226.240.241:34817 ESTAB
11-05                    PAM 万能口令仍可从公网登录 root
```

→ 两条链的**凭据、来源 IP、落盘时间互不重叠**，且 10-26 那条的键已被删、PAM 模块却留着：判定为至少两次独立失陷、两条独立持久化链并存。

## 5. 结论怎么落

- 该主机对第三方可见：你在上面写的公钥、建的 SOCKS/SSH 隧道、读取的凭据全部暴露给仍在线的第三方通道。
- 因此：**不要在这类主机上长期落地自有密钥/隧道**；如必须使用，走一次性通道（单次命令），并记录「我方凭据已进入第三方可见范围」，交付时给出轮换建议。
- 横向到此为止的判断依据：RAT 能力面含 `SshData/Socks5Data/TunnelData/ExecResult` 时，对方同样能把这台机当跳板，你的内网探测可能被对方观测甚至被反向利用。
- 处置顺序（取证阶段不要执行）：固定证据 → 出站阻断 C2 → 停 unit/删软链 → 删陌生键与 PAM 模块并还原 `/etc/pam.d/sshd` → 轮换所有口令/密钥 → 整机重建。

## 6. 失败/误判清单

| 现象 | 原因与对策 |
|---|---|
| `grep /var/log/secure` 没结果 | 日志轮转/发行版路径不同；用 `/var/log/secure*`、`auth.log*`，再补 `journalctl -u sshd` |
| 历史键查不出来 | 只比对了注释没比对指纹；日志记的是 `SHA256:` 指纹，用指纹集合做 `comm` |
| 键的注释当成归属证据 | 注释是攻击者自填；判我方/第三方要靠工单、trace、来源 IP 与操作时间，不能靠 `xxx@yyy` 字样 |
| 用 mtime 判断植入时间 | `touch` 可回填；优先 `stat %z`（birth），并与同批 `/usr` 文件对比 |
| `ss -lntp` 干净就判无害 | 反向连接型远控不监听；必须看 `ss -tnp` 的 ESTAB |
| 只查 `/etc/systemd/system` | 漏 `/usr/lib/systemd/system`、`/lib/...`、`*.d/`、user unit |
| 发现一条链就收工 | 多链是常态；必须先做历史键审计再下「几次失陷」的结论 |
