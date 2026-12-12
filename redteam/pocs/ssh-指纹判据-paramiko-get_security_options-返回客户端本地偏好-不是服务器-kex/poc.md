# 错误写法（返回本地偏好，与目标无关）
t = paramiko.Transport((host, 22)); t.start_client()
print(t.get_security_options().kex)   # == Transport._preferred_kex，客户端本地默认值

# 正确写法 A：raw socket 读服务器 KEXINIT
# 1) 读 banner 行  2) 先发自己的 banner "SSH-2.0-xxx\r\n"（漏发会被 RST）
# 3) 发 SSH_MSG_KEXINIT(type 20, cookie16, 10 个 name-list, bool, uint32)
# 4) 读 packet: uint32 packet_length + byte padding_len + payload
# 5) 解析 10 个 name-list：kex / hostkey / enc c2s / enc s2c / mac c2s / mac s2c / comp c2s / comp s2c / lang c2s / lang s2c

# 正确写法 B（最省事，已安装）
nmap -sV -Pn -p22 --script ssh2-enum-algos,ssh-hostkey,ssh-auth-methods HOST

# 版本夹逼判据
#  - kex 列表含 mlkem768x25519-sha256          -> >= 9.9/10.0
#  - kex 列表含 ext-info-s 或 kex-strict-s-v00@openssh.com -> >= 9.6
#  - 含 diffie-hellman-group1-sha1 / gex-sha1 且无上述两项 -> 典型 7.x
