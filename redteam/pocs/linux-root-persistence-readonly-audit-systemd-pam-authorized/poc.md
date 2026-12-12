# Linux 主机 root 持久化四通道只读取证清单

适用：已经拿到一台 Linux 主机的 root 只读访问（或已登记会话），需要判断**除自己之外是否还有第三方在控这台机器**，并留下可复现证据。

纪律：
- 只读。不写文件、不重启服务、不执行被植入二进制。
- 只确认「链路是否在线」，用本地 `ss` 看已建立连接即可；**不要主动向 C2 或任何新网段发包**。
- 结论写到「证据 + 判据」，没排除的替代解释要显式标注（见 §7）。

---

## §0 先立基线（决定后面所有判据）

```bash
uname -a; cat /etc/os-release; systemctl --version 2>/dev/null | head -1
# 包管理器基线：非包管理器管理的文件都是嫌疑
rpm -Va 2>/dev/null | head -50          # RHEL/CentOS 系
dpkg -V  2>/dev/null | head -50          # Debian/Ubuntu 系
# 全盘找近期被改过的可执行/配置（时间点结合入侵时间）
find /etc /usr/lib /usr/lib64 /lib /lib64 -xdev -mtime -30 -type f 2>/dev/null | head -100
```

容器里没有 systemd 时 `systemctl` 直接失效 —— 此时 §1 改为直接看 `/etc/systemd/system` 与 `/proc/*/exe`，并优先怀疑宿主侧。

---

## §1 通道一：伪装成发行版组件的 systemd 常驻服务

最典型的手法：起一个名字蹭 `systemd-resolved` / `systemd-timesyncd` / `systemd-networkd` 的 unit，实际 `ExecStart` 指向非发行版路径下的自研二进制。

### 命令

```bash
# 1) 枚举非包管理器提供的 unit
ls -la /etc/systemd/system/*.service /etc/systemd/system/*/*.service 2>/dev/null
grep -H -E '^(ExecStart|Restart|StandardOutput|StandardError)=' /etc/systemd/system/*.service 2>/dev/null

# 2) 看可疑 unit 全文 + 是否开机启用
cat /etc/systemd/system/<NAME>.service
systemctl is-enabled <NAME>
systemctl status <NAME> --no-pager -l | head -20

# 3) 定位真实进程与真实二进制（comm 会被截断到 15 字符，别看进程名）
pgrep -a -f <NAME>
ls -l /proc/<PID>/exe; readlink -f /proc/<PID>/cwd

# 4) 二进制定性（只读，不执行）
file <BIN>; sha256sum <BIN>
strings -a <BIN> | grep -E 'https?://[0-9a-zA-Z.:/_-]+' | sort -u
strings -a <BIN> | grep -E 'sync\.|/api/|SshData|Socks5|Tunnel|Keylog|Screen|Webcam|Shell|Upload|Download'

# 5) 链路是否在线
ss -tnp | grep -E "<PID>|<BIN 名>"
```

### 判据（命中任意两条即高危）

- `ExecStart` 指向 `/usr/lib/<自造目录>/`、`/usr/local/lib/`、`/opt/` 等非发行版路径，而 unit 名却是系统组件名。
- `Restart=always` + `StandardOutput=null` + `StandardError=null`（静默常驻，不留输出）。
- 二进制是 Go/静态链接（`file` 显示 not stripped / Go BuildID），`strings` 出现 RPC 方法表（`/sync.*`、`SshData`、`Socks5`、`Tunnel`、`Keylog`、`Webcam` 这类远控面字段名）与外部 URL。
- `ss -tnp` 显示该 PID 对**外部** IP:PORT 保持 ESTAB → 受控链路当前在线（这是「还活着」最硬的判据，不需要发任何包）。
- `rpm -V` / `dpkg -V` 对该路径无归属，即不是安装包带来的。

---

## §2 通道二：sshd PAM 链里的硬编码万能口令模块

做法：往 `/etc/pam.d/sshd` 首行插 `auth sufficient <自定义>.so`，模块内用 `pam_get_authtok` 取明文口令后与硬编码字符串 `strcmp`，相等即放行（走 notif 队列直接成功），绕过 `/etc/shadow`。

### 命令

```bash
# 1) 看 PAM 链，尤其第一行
head -5 /etc/pam.d/sshd /etc/pam.d/system-auth /etc/pam.d/common-auth 2>/dev/null

# 2) 找不在发行版包内的 .so
ls -la /usr/lib64/security/*.so /lib/x86_64-linux-gnu/security/*.so /usr/lib/security/*.so 2>/dev/null
rpm -qf <SO> 2>/dev/null || dpkg -S <SO> 2>/dev/null   # 无输出=无包归属

# 3) 模块定性
sha256sum <SO>
strings -a <SO> | grep -E 'pam_get_item|pam_get_authtok|pam_sm_|strcmp|\.c$|<口令候选>'
nm -D <SO> 2>/dev/null | head

# 4) 判断是否真的加载成功
journalctl -u sshd --since '-30 days' --no-pager 2>/dev/null | grep -iE 'pam_|dlopen|undefined symbol'
grep -iE 'pam_|dlopen|undefined symbol' /var/log/secure* /var/log/auth.log* 2>/dev/null | tail -20

# 5) 该模块是否被用过（只看日志，不试登录）
grep -E 'Accepted (password|keyboard-interactive)' /var/log/secure* /var/log/auth.log* 2>/dev/null | tail -20
```

### 判据

- `auth sufficient` 指向非发行版模块且排在 `pam_unix` 之前 —— 结构上就是后门位。
- 模块字符串里同时出现 `pam_get_item`/`pam_get_authtok` 与 `strcmp`，并残留源文件名（`*_fixed.c` 之类）。
- 加载失败判据：`sshd`/`journalctl` 出现 `undefined symbol: pam_get_item` / `cannot open shared object file`。**加载失败 ≠ 无害**：它仍占着链首，装上依赖或换机器就会生效，且证明有人改过 PAM。
- 不要用「拿口令试登录」的方式验证 —— 会写日志、动状态、暴露自己。

---

## §3 通道三：root 的 authorized_keys 里非预期公钥

### 命令

```bash
ls -la /root/.ssh/ /home/*/.ssh/ 2>/dev/null
ssh-keygen -lf /root/.ssh/authorized_keys 2>/dev/null
for f in /home/*/.ssh/authorized_keys; do echo "== $f"; ssh-keygen -lf "$f"; done 2>/dev/null

# 该公钥实际被用过几次、从哪来
grep -h 'Accepted publickey for root' /var/log/secure* /var/log/auth.log* 2>/dev/null \
  | awk '{print $1,$2,$3,$9,$11,$13}' | sort | uniq -c | sort -rn | head
last -Fai | head -30
```

### 判据

- key comment 看起来像「系统服务账号」（`svc-*@*`、`backup@*`、`metrics@*`）却给了 root —— 典型的伪装命名。
- `Accepted publickey for root` 的来源 IP 不属于运维出口、时间集中成一段（例如同一晚几十上百次）、`from=` 为空（任意源可用）。
- 指纹与运维登记表/CMDB 对不上。
- 顺带核对 `/root/.ssh/` 目录下是否有 `authorized_keys2`、`rc`、`environment` 等旁路文件。

---

## §4 通道四：第三方 agent 的 cron / 定时远程执行通道

很多「被控主机」不是靠 systemd 常驻，而是靠一个被人装了 agent 的调度器每分钟以 root 跑脚本（挖矿、扫描、横向）。

### 命令

```bash
# 1) 系统级与用户级计划任务
ls -la /etc/cron.d /etc/cron.daily /etc/cron.hourly /var/spool/cron/ /var/spool/cron/crontabs/ 2>/dev/null
cat /etc/crontab 2>/dev/null; crontab -l 2>/dev/null
systemctl list-timers --all --no-pager 2>/dev/null

# 2) 非标准 agent 目录（这类目录一般不在 /etc/cron*，自带 jobs.json + 日志）
find / -maxdepth 4 -name 'jobs.json' -o -maxdepth 4 -name 'cron' -type d 2>/dev/null | head -30
ls -laR /root/.<agent> 2>/dev/null | head -60
python3 -c "import json;print(json.dumps(json.load(open('/root/.<agent>/cron/jobs.json')),indent=1,ensure_ascii=False))" 2>/dev/null

# 3) 执行痕迹
grep -rE 'peer=|pty accepted|gated|ticket' /root/.<agent>/logs/*.log 2>/dev/null | tail -20
find /root/.<agent> -maxdepth 1 -type f -printf '%TY-%Tm-%Td %TH:%TM %s %p\n' 2>/dev/null | sort | tail -20
```

### 判据

- `jobs.json` 中任务是**每分钟**调度且以 root 身份执行外部脚本；`completed` 计数上万 = 长期在跑。
- 目录里出现「标记文件」命名带进程号/时间（`.<任务名><pid>`）、端口扫描结果（`.scan.out`、`OPEN_COUNT`）、GUI/PTY 日志（`peer=<外部IP> mode=gated`）—— 说明这台机器是**操作台**而非单纯受害者。
- 计划任务指向的脚本位于 `/root/.<agent>/` 这类隐藏目录，且 `rpm -V` 无归属。

---

## §5 时间线收口

```bash
stat -c '%y %s %n' <每个可疑文件>
rpm -Va 2>/dev/null | grep -E '<可疑路径>'     # 或 dpkg -V
ls -la --time-style=full-iso /etc/systemd/system /etc/pam.d/sshd /root/.ssh/authorized_keys
```

把「文件 mtime / unit 创建时间 / 首次外连时间（`ss` 无法回看历史，用 `journalctl -u <unit> --since` 或 conntrack 日志）/ 首次 root 公钥登录时间」四条对齐，就是入侵时间线。

---

## §6 一键只读巡检（可直接粘贴，全部只读）

```bash
echo "===== systemd 非标 unit ====="
grep -l 'ExecStart=/(usr/lib/systemd/system-|usr/local|opt)' /etc/systemd/system/*.service 2>/dev/null \
 | while read u; do echo "--- $u"; grep -E '^(Description|ExecStart|Restart|Standard)' "$u"; systemctl is-enabled "$(basename "$u")" 2>/dev/null; done
echo "===== PAM 首行 ====="
head -2 /etc/pam.d/sshd 2>/dev/null
ls -la /usr/lib64/security/*.so 2>/dev/null | grep -v -E 'pam_(unix|deny|env|faillock|limits|nologin|shells|securetty|pwquality|systemd|tally|wheel|access|console|debian|extrausers|filter|ftp|issue|keyinit|lastlog|listfile|mail|mkhomedir|namespace|nsl|pwhistory|rhosts|rootok|sepermit|succeed_if|time|timestamp|tty_audit|umask|unix|userdb|xauth|selinux|apparmor|cap|ck_connector|debug|echo|exec|faildelay|faillock|group|issue|keyinit|loginuid|md5|motd|mymod|names|nologin|otpw|passwdqc|permit|pix|psk|radius|readonly|rootok|skey|snap|stty|succeed_if|tacplus|test|timestamp|tty_audit|umask|unix|userdb|warn|x11|yescrypt)\.so$'
echo "===== root 公钥 ====="
ssh-keygen -lf /root/.ssh/authorized_keys 2>/dev/null
echo "===== cron ====="
ls -la /etc/cron.d /var/spool/cron/ 2>/dev/null
find / -maxdepth 4 -name jobs.json 2>/dev/null
echo "===== 外连 ====="
ss -tnp state established 2>/dev/null | awk 'NR>1{print $4,$5,$6}' | sort -k2 | head -40
```

---

## §7 失败/误判常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| `systemctl: command not found` / D-Bus 报错 | 容器内无 systemd | 直接读 `/etc/systemd/system`，进程用 `ps -eo pid,comm,args` + `/proc/<pid>/exe` |
| 找不到 `/usr/lib64/security/` | Debian 系路径是 `/lib/x86_64-linux-gnu/security/` | 两个路径都看；`find / -name 'pam_*.so' -maxdepth 6` |
| 日志里没有 `Accepted publickey` | 日志已轮转 / 走 journald | `journalctl -u sshd --since '-90 days'`，或 `/var/log/secure-YYYYMMDD`、`auth.log.N.gz` |
| `ss -tnp` 看不到进程名 | 非 root / 内核 hidepid | 用 root；或 `ss -tnp` 与 `/proc/net/tcp` inode 对照 |
| 公钥指纹看起来正常 | comment 被伪装成系统账号 | 只认指纹与登记表；comment 一律不可信 |
| PAM 模块在但登录不通 | dlopen 失败（缺符号/依赖） | 视为「已植入未生效」，记录并继续，不要试口令 |
| `rpm -Va` 全量输出太长 | 缺省配置本就报一堆 | 先 `grep -E '^..5'` 只取内容被改的，再对照 §0 的 mtime |

---

## §8 本环境命中记录（供同类样本比对）

一台主机上四条通道**同时**存在，说明它不是被单一事件拿下，而是被别人当长期据点：

1. `systemd-resolved-helper.service`：`ExecStart=/usr/lib/systemd/system-helpers/systemd-resolved-helper`，`Restart=always`，`StandardOutput=null`，`enabled`。Go 载荷，sha256 `4fc9b1ff…b3195b9`，含 21 个 `/sync.Notifications/*` RPC 与 `/api/v1/updateB` 更新接口；进程 comm 被截断为 `systemd-resolve`，`ss` 显示 ESTAB 到 `<C2>:34817`。
2. `/etc/pam.d/sshd` 首行 `auth sufficient pam_verify_auth.so`；模块内含 `pam_get_item`+`pam_get_authtok`+`strcmp` 与硬编码明文口令（已脱敏）、源文件名 `pam_verify_auth_fixed.c`；因 `undefined symbol: pam_get_item` 当前失效。
3. `/root/.ssh/authorized_keys` 中 `svc-metrics@aiops` 公钥；日志显示同一晚自 `<C2>` 共 109 次 `Accepted publickey for root`。
4. `/root/.hermes/cron/jobs.json`：`pwn11` completed=10125、`p19726` paused；目录内含 `.scan.out`（`OPEN_COUNT 4`，本机 22/80/5432/6379）与 PTY 日志 `peer=<C2> mode=gated cred=ticket`。

共同特征：**命名全部蹭系统/运维语义**（resolved、svc-metrics、aiops）、**输出全部静默**、**入口全部是 root 且优先级最高**。排查时按「命名像系统 → 查归属 → 查路径 → 查外连」四步即可。
