# 场景
目标主机（Windows）可到 MySQL 3306，但主机与跳板机上都没有 mysql.exe / php / python / MySQL ODBC 驱动，tunnel_deploy 也不可用（suo5 适配器在 Windows 会话误用 POSIX `pwd` 判工作目录失败）。

# 做法
用 session_write 把一段 PowerShell 落到 webshell 主机（如 C:\Windows\Temp\zzmy.ps1），脚本内 Add-Type 编译一个最小 MySQL 客户端（C#）：
- TcpClient 连接 3306，读握手包，取 salt=part1(8B)+part2(12B)
- mysql_native_password 认证：token = SHA1(pass) XOR SHA1(salt + SHA1(SHA1(pass)))
- 组装 capability 0xAA205（含 PROTOCOL_41/SECURE_CONNECTION/PLUGIN_AUTH，指定 db 再加 0x8），charset 33
- 若服务端回 0xFE auth-switch：解析插件名与新 salt 重算 token 再发
- COM_QUERY(0x03+SQL) 后按 length-encoded 解析列数、列定义、EOF、行集
- 结果写 TSV 到本地文件并回显前 3.5KB；多条 SQL 用 ";;" 分隔
代码要点：length-encoded int/str 解析、行内 NULL=0xFB、EOF 包 len<9 结束。

# 判据
返回 "version() 5.7.17 / current_user() root@% / @@hostname ..." 即协议实现正确、认证成功。

# 复用注意
- MySQL 8 默认 caching_sha2_password 需另实现 RSA 公钥加密或先取公钥，本客户端只覆盖 mysql_native_password（5.7 常见）。
- 中文/非 UTF8 列可能乱码，按库字符集调整 Encoding。
- 数据敏感：只读查询优先，输出文件收尾删除。