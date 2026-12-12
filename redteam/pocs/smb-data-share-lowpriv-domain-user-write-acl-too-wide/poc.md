# Windows SMB 业务共享对普通域用户可写（Share/NTFS ACL 过宽）

## 结论
目标 Windows 文件/应用服务器上某个业务资料共享（本例 `relevamiento`）对**普通域用户**开放写权限，
同账号对 `C$`、`pai`、`gestionFirewall` 均被拒。属于逐共享的 ACL 配置缺陷（低危，但可作为投递与篡改面）。

## 前置条件
1. 已获得**任一普通域账号**明文口令（本例 `CORREO\<user>`，口令不落库）。
2. 执行点在能访问 `<HOST>:445` 的内网 Windows 主机上（本例 192.168.199.120 的 aspx 命令会话）。
3. 不需要管理员权限、不需要 NT 哈希、不需要 PtH。

## 步骤 1：枚举共享
```cmd
net view \\192.168.199.245
```
回显（西语系统）：
```
relevamiento      Disco
pai               Disco
KLSHARE           Disco
gestionFirewall   Disco
```

## 步骤 2：确认身份与既有会话
```cmd
whoami
net use
```
`whoami` 显示普通域用户即符合前提；如已有指向该主机的会话，注意它用的是哪个凭据
（必要时 `net use * /delete /y` 后重连，避免缓存身份造成误判）。

## 步骤 3：读基线（确认可读、看清目录内容）
```cmd
dir \\192.168.199.245\relevamiento
```
该共享保存行内网页/业务资料副本（如 bancapersonal、caja、legales、seguridadinterna 等目录/文件）。

## 步骤 4：写入无害测试文件
```cmd
echo zz_probe>C:\Windows\Temp\zz_probe.txt
copy C:\Windows\Temp\zz_probe.txt \\192.168.199.245\relevamiento\zz_probe.txt
```
成功回显：
```
        1 archivo(s) copiado(s).
```

## 步骤 5：回读确认落盘
```cmd
dir \\192.168.199.245\relevamiento
```
目录里出现 `zz_probe.txt` → 写入生效（不是客户端误报）。

## 阴性对照（同一账号，证明是共享级 ACL 差异）
```cmd
net use \\192.168.199.245\C$
:: Error de sistema 5. Acceso denegado
dir \\192.168.199.245\pai
:: Acceso denegado
```

## 判据
| 现象 | 结论 |
|---|---|
| `copy` 回 `1 archivo(s) copiado(s)` / `1 file(s) copied` 且 `dir` 可见 | 该共享可写，成立 |
| `copy` 回 `Acceso denegado` / `Access is denied` | 该共享不可写 |
| 只有 `C$`/`ADMIN$` 被拒 | 与本题无关，普通用户本就无权，不能作为阴性对照以外的证据 |

## 常见失败原因
- **Share 权限给了 Write，但 NTFS 拒绝**：SMB 写需要 Share 与 NTFS 两套 ACL 同时放行。
- **从 Linux 直接 smbclient/impacket 测不通**：目标可能强制 SMB signing / 禁用 NTLM，或缺少域内 kerberos 票据；
  改从已控 Windows 主机用 `net use`/`copy` 执行更贴近真实攻击者路径。
- **身份不是预期账号**：`net use` 复用了既有会话凭据；先 `net use * /delete /y` 再重连。
- **测试对象是管理共享（C$/D$/ADMIN$）**：普通域用户必然被拒，不代表普通共享不可写。

## 影响与后续利用方向
- 篡改该共享中的网页/业务资料副本 → 若 IIS/Apache 或业务程序指到该共享，可造成内容篡改、客户端被投毒。
- 作为横向投放点：写入 `.lnk` / `.hta` / 脚本 / 宏文档，等待共享用户打开（需结合社工或目录监听）。
- 结合共享内的备份资料可进一步信息收集（本轮仅验证写权限，未遍历/未外带）。

## 操作纪律
- 只写**无害、随机文件名**的测试文件，写入前记录，验证后删除。
- 不覆盖、不改名、不替换任何既有业务文件。
- 本轮测试文件 `zz30971_w.txt` 因预算中止未清理，后续应补充删除。