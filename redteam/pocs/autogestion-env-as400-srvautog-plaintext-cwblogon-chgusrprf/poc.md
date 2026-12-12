# BMV-AutoGestion .env 明文 AS/400 高权 profile 口令 → 可重置任意员工 profile

> 客户端具名标识、真口令均已脱敏。复现时从目标 .env 现读口令，本条目不留原文。

## 1. 前置条件

- 目标为 Windows 应用主机，站点目录如 `C:\<APACHE_DIR>\htdocs\autoGestion`（PHP/Laravel 结构：`.env` + `app/Http/Controllers/`）。
- 已具备以下任一能力：
  - 读该目录：SMB 管理共享（`C$`/`ADMIN$`）、任意文件读、备份/归档泄露；
  - 该主机任意命令执行：webshell / PHP 命令马 / RCE / 计划任务。
- 主机安装 **IBM i Access for Windows**（`cwblogon.exe` 通常位于
  `C:\Program Files (x86)\IBM\Client Access\cwblogon.exe`）。
- 目标 IBM i 侧存在业务库（本例 `SIDEBA`）与一个被应用使用的高权 profile（本例 `SRVAUTOG`）。

## 2. 取凭据（只读）

```cmd
type C:\<APACHE_DIR>\htdocs\autoGestion\.env
```

命中示例（值已脱敏）：

```
KEY_CONTRA=<REDACTED>            # AS/400 profile SRVAUTOG 的明文口令
DB_HOST=127.0.0.1
DB_USERNAME=root
DB_PASSWORD=                     # 空口令（本机 MySQL）
# 另有多组下游 MSSQL / SOS / BMVWeb 连接串
```

判据：
- `KEY_CONTRA` 为**明文**（非 base64、非 encrypt 包裹），长度 8–16 的随机串，直接可用于登录。
- 同文件常同时暴露本机 DB 与下游业务库凭据，一并取证。

## 3. 验证凭据有效（非破坏，首选）

```cmd
"C:\Program Files (x86)\IBM\Client Access\cwblogon.exe" SIDEBA /u <PROFILE> /p <KEY_CONTRA 值>
```

- 成功回显（IBM i Access para Windows V7R1，西语环境）：
  `Se han almacenado satisfactoriamente el ID de usuario y la contraseña en la antememoria de IBM i Access para Windows`
  且 `EXITCODE=0`；凭据已写入当前用户 IBM i Access 缓存。
- 失败：`Access denied` / 用户口令错误 / `EXITCODE!=0` → 口令已轮换，换 .env 其它值或放弃该路线。

**为什么用 cwblogon 判真**：它不执行业务命令、不改任何口令，只做一次认证并把凭据写入缓存 —— 是最低影响的在线验证手段。

## 4. 确认权限面（只读审源码）

```cmd
type C:\<APACHE_DIR>\htdocs\autoGestion\app\Http\Controllers\HomeController.php
```

关键逻辑（原文结构，值已脱敏）：

```php
$comandoLogin = 'CWBLOGON SIDEBA /u <PROFILE> /p ' . $clave;
exec($comandoLogin, ...);
...
exec('CHGUSRPRF USRPRF('. $usuarioSistema .') PASSWORD('. $passwordTemporal .')');
// $passwordTemporal = genpassword(8 或 10) 随机生成，不落库
```

结论：
- 应用以 `SRVAUTOG` 身份登录 IBM i；
- 随后对**任意员工 profile**（`$usuarioSistema` 由前端/DB 提供）执行 `CHGUSRPRF ... PASSWORD(...)`
  → `SRVAUTOG` 具备全体员工 profile 的改密权限；
- 临时口令为随机值且不持久化，因此攻击者拿到 `SRVAUTOG` 后**无法从库里反推**，只能重新执行改密。

即：读一个 `.env` 文件 ≈ 得到一个能重置整个员工目录 AS/400 口令的高权账号。

## 5. 影响链

1. `.env` 泄露 → `SRVAUTOG` 口令到手（明文、当前有效，已实测登录成功）。
2. 以 `SRVAUTOG` 登录 → 对指定员工 profile `CHGUSRPRF ... PASSWORD(<已知临时口令>)`。
3. 以该员工 profile + 临时口令登录 5250/DRDA/FTP → 落到 `SIDEBA` 等核心业务库；
   若 profile 带 `*ALLOBJ`/特殊权限，可进一步提权（参考 IBM i 相关条目）。
4. 员工 profile 被改密本身即是业务中断/账号接管，可做定向钓鱼与社会工程（冒充员工身份）。

## 6. 失败排查

| 现象 | 原因 | 处理 |
|---|---|---|
| 找不到 cwblogon.exe | 32/64 位安装路径不同 / 未装 IBM i Access | `dir /s /b "C:\Program Files*\IBM\Client Access\cwblogon.exe"` |
| 回显写入缓存失败 / 无 HKCU | 以 SYSTEM 或服务身份运行，无用户注册表 | 换交互用户或改用 DRDA 446 / 5250 客户端验证 |
| 登录失败 | 口令已轮换，应用配置未同步 | 以回显为准；轮询其它配置副本 |
| CHGUSRPRF 报 CPF 错误 | profile `*DISABLED`、口令规则不满足、无 *SECADM 权限 | 读原始 CPF 消息码再判定 |
| 应用改了员工口令但 .env 未变 | 正常设计（临时口令随机且不落库） | 不要试图从 DB 反查 |

## 7. 检测/防御要点（供防守方复用）

- 禁止把高权 AS/400 profile 口令写进明文 `.env`；改用 IBM i 侧受限服务 profile + 应用专用权限。
- 服务 profile 不应具备对全体员工 profile 的 `CHGUSRPRF` 能力，应走 IBM i 自带口令自助流程或按人授权。
- 审计 IBM i 侧 `CHGUSRPRF` 调用来源，锁定应用主机 IP 与 profile。