# Linux 宿主植入取证：伪装成 systemd-* 组件的 root 级远控

## 0. 适用场景与前置

- 场景：已经拿到某台 Linux 主机的 root（或可读 `/etc/systemd`、`/proc`、`/var/log`）会话，需要回答「这台机是不是还有第三方在控」——横向时判断落脚点归属、交付时给出入侵取证结论。
- 前置：只读权限即可；**不需要**（也不允许）连接 C2。
- 纪律（比技术更重要）：
  1. **全程只读**：不连 C2、不 kill 进程、不改/删文件、不 `systemctl stop`。停服务会同时毁掉证据和对方的告警基线。
  2. 先记时间锚点：`date -Is`、`uptime`、各 unit 的 `ActiveEnterTimestamp`，后面对时间线全靠它。
  3. 结论要写清边界：能证明「检查清单内没有第二处」，不等于「全盘干净」；没有文件 hash 基线时无法排除二进制替换型 rootkit。

## 1. 找冒充系统组件的 unit

**别只查 `/etc/systemd/system`** —— 要一起看 `/usr/lib/systemd/system`、`/lib/systemd/system`、`*.d/` drop-in 和 user unit。

```bash
# 全目录列出 *.service 的落盘时间，末尾即最新
for d in /etc/systemd/system /usr/lib/systemd/system /lib/systemd/system; do
  find "$d" -maxdepth 1 -name '*.service' -printf '%TY-%Tm-%Td %TH:%TM  %p\n'
done | sort | tail -25

# 名字冒充 systemd- 前缀的一律展开
systemctl list-unit-files --type=service --no-legend | awk '{print $1}' | grep -E '^systemd-' |
while read -r u; do echo "--- $u"; systemctl cat "$u"; \
  systemctl show "$u" -p FragmentPath -p ExecStart -p User -p MainPID -p ActiveEnterTimestamp; done
```

**判据（反常点，命中 2 条以上就可疑）**

- 名字 `systemd-*-helper` / `systemd-resolved-*` 之类，但发行版本没有这个组件；
- `Documentation=man:systemd-resolved.service(8)` 这类「抄 man page」的伪装注释；
- `ExecStart` 指向 `/usr/lib/systemd/system-helpers/`、`/usr/local/lib/systemd/` 这类非发行版路径；
- `WantedBy=multi-user.target` 且 `multi-user.target.wants/` 里软链存在（开机自启 = enabled）；
- `Restart=always` + `RestartSec` + `OOMScoreAdjust=-500`（防杀、抗 OOM 的长期驻留参数）；
- `StandardOutput=null`（藏日志）。

## 2. 文件指纹与出生时间

```bash
f=/usr/lib/systemd/system-helpers/systemd-resolved-helper
sha256sum "$f"
stat -c '%n %s mtime=%y birth=%z %U:%G %a' "$f"
file "$f"
rpm -qf "$f" 2>/dev/null || dpkg -S "$f" 2>/dev/null || echo "! 包管理器无属主"
```

**判据**

- `birth`（`%z`，crtime）**远晚于**系统安装时间，且和其他 `/usr` 下二进制不在同一批 —— 这是最强的单条时间证据；`mtime` 可被 `touch` 伪造，**birth 不会**。
- 包管理器查不到属主（非 rpm/deb 装的文件），但文件摆在 `/usr/lib` 下 = 有人手工放进去的。
- 形态：`ELF 64-bit LSB executable, x86-64, statically linked, stripped` + 几十 KB 单文件（Go/Rust/C 静态编译远控的典型），比正规 systemd 组件小得多。

## 3. 能力面与硬编码 C2

```bash
strings -a "$f" | grep -aiE 'https?://|/api/v[0-9]/|grpc|sync\.'
strings -a "$f" | grep -aoiE 'ssh|socks5|tunnel|upload|screen|webcam|mic|keylog|clipboard|exec'
```

**判据**：出现「C2 的 IP:port / 域名」+「一组 service/method 名」的组合，说明它是**全功能远控**而不是挖矿或扫描器。

本次样本（泛化后的能力面清单，可作 IOC 关键词）：

```
https://<C2_IP>:<PORT>
/sync.Notifications/Connect
/sync.Notifications/SshData
/sync.Notifications/Socks5Data
/sync.Notifications/TunnelData
/sync.Notifications/FileUpload
/sync.Notifications/ScreenData
/sync.Notifications/WebcamData
/sync.Notifications/MicData
/sync.Notifications/ScreenshotReport
/sync.Notifications/KeylogReport
/sync.Notifications/ClipboardReport
/sync.Notifications/ExecResult
/api/v3/syncD          # HTTP 备选回连
/api/v1/updateB        # HTTP 备选下载/更新
```

含义直接对应攻击者能力：SSH 通道、SOCKS5 代理、隧道、文件上传、截屏、摄像头、麦克风、键盘记录、剪贴板、命令执行。**看到 `SshData`+`Socks5Data`+`ExecResult` 同时存在，就是「对方把主机当跳板用」的实证**，比一个反弹 shell 严重得多。

## 4. 进程与网络（反向连接型没有监听端口）

```bash
systemctl status <unit> --no-pager | head
systemctl show <unit> -p MainPID -p ActiveEnterTimestamp
ss -tnp | grep -F '<C2_IP>'
ss -lntp          # 注意：无监听 不代表 无害
readlink /proc/<pid>/exe
```

**判据**

- `ESTAB <内网IP>:<随机高端口> → <C2_IP>:<PORT> users:(("systemd-resolve",pid=...))`
  —— 进程名被 **comm 15 字符截断**成 `systemd-resolve`，看起来像系统组件，实际是 `systemd-resolved-helper`。
- 该进程**没有任何监听端口**：远控是主动反向连出的。所以「`ss -lntp` 干净」完全不能作为无害依据，这是最常见的误判。
- `ActiveEnterTimestamp` 与文件 `birth` 同一分钟 → 落盘即启动。

## 5. 植入路径：谁把它放上去的（登录链）

```bash
grep -aE 'Accepted (publickey|password)' /var/log/secure /var/log/auth.log* | tail -20
ssh-keygen -lf /root/.ssh/authorized_keys
ls -la /root/.ssh/; stat -c '%n %y' /root/.ssh/authorized_keys
journalctl -u <unit> --no-pager | head -40
ausearch -ts recent -m SERVICE_START 2>/dev/null | tail
```

**判据**

- `Accepted publickey for root from <C2_IP>` 在 unit 落盘前 N 分钟（本例 22:07/22:09 登录，22:12 落盘）多次出现 → 植入动作与登录一一对应；
- `authorized_keys` 里多出一把**带人工注释**的 ED25519 key，且**存在早期备份**（如 `~/.ssh/.ak.orig.YYYYMMDD`）只含旧 key → 可确定该 key 是后加的（先备份再追加是典型操作手势）；
- 同一 C2 IP 既出现在登录日志、又出现在 `ss` 的 ESTAB → 把「谁登录」和「谁在连」串成同一条链。

## 6. 排除第二植入（并如实写明边界）

```bash
find /etc/systemd /usr/lib/systemd -newermt '<植入当日>' -type f      # 当日新增 unit/drop-in
cat /var/spool/cron/root /etc/crontab 2>/dev/null; ls -la /etc/cron.d
cat /etc/ld.so.preload 2>/dev/null                                    # 无输出才正常
awk -F: '$3==0 {print $1}' /etc/passwd                                # uid0 账号
for p in /proc/[0-9]*/exe; do l=$(readlink "$p" 2>/dev/null); \
  case "$l" in *'(deleted)'*) echo "$p $l";; esac; done               # 删文件后仍在跑的进程
systemctl list-timers --all --no-pager
ss -lntup
```

**判据/边界**：清单内无第二处，只能写「未发现第二处植入（受限于未做全盘 hash 基线比对）」。**不要**写成「主机干净」。

## 7. 常见误判与失败原因

| 现象 | 真相 |
|---|---|
| 只查 `/etc/systemd/system` 没发现 | 漏了 `/usr/lib/systemd/system`、`/lib/...`、`*.d/` drop-in、user unit |
| `ps` 看到 `systemd-resolve` 就当系统组件 | comm 15 字符截断伪名；必须看 `/proc/pid/exe` 与 unit 的 `FragmentPath` |
| `ss -lntp` 没异常就判无害 | 反向连接型不监听；必须看 `ss -tnp` 的出站 ESTAB |
| 用 `mtime` 判断植入时间 | `touch` 可回填；用 `stat %z`（birth）配合包内同批文件对比 |
| 为了「确认」去连 C2 | 禁止：暴露防守方位置、触发对方处置，且破坏证据 |
| 直接 `systemctl stop` / `kill` | 证据损坏，对方可能立刻走第二通道 |
| 认为找到 unit 就完了 | 还要确认 authorized_keys 里是否留了长期凭据（key 比服务更隐蔽） |

## 8. 本次观测到的 IOC（供同类目标比对）

- 伪装 unit：`systemd-resolved-helper.service` → `/usr/lib/systemd/system-helpers/systemd-resolved-helper`
- 二进制 sha256：`4fc9b1ff7a64ee014a87e5c096313dbbc2970eeca68be8c05cac3af3bd3195b9`（82768B，ELF64 static stripped）
- C2：`https://138.226.240.241:34817`（gRPC `sync.Notifications`，22 个方法）；HTTP 备选 `/api/v3/syncD`、`/api/v1/updateB`
- 植入用的 root 公钥指纹：`ED25519 SHA256:XWUKpu0X5X04qpFG6R+P1j/QnL6AlLPpMldvc/jvt08`（注释指向对方运维机名），伴随 `deploy@ops` 另一把
- 时间线：22:07–22:09 四次 key 登录 → 22:12:11 落盘 → 22:12:28 首启 → 22:17:27 重启后稳定在线

## 9. 处置建议（取证阶段不执行）

固定证据（unit 文件 + 二进制 + `ss`/`journalctl` 输出 + `authorized_keys` 及其备份）→ 出站阻断 C2 → `systemctl disable --now` + 删 wants 软链 → 删除陌生 key → 轮换 root 凭据/密码、审计该 key 能到的所有主机 → 全盘基线比对再看是否有第二通道。若这是客户资产，还需评估「对方已用该机当 SSH/SOCKS5 跳板横向过哪些内网」——按 session 日志回放其出站连接。
