# SSH 认证方式零凭据判定（paramiko auth_none oracle）

## 原理
OpenSSH 在 `SSH2_MSG_SERVICE_ACCEPT` 后收到的第一条 `SSH2_MSG_USERAUTH_REQUEST` 若是 "none" 方法，
服务器会用 `SSH2_MSG_USERAUTH_FAILURE` 回一个**可继续认证方法列表**。这个列表直接反映 sshd 配置：
- `['publickey']` → `PasswordAuthentication no` 且 `KbdInteractiveAuthentication no`，**口令面不存在**
- `['publickey','password']` → 口令认证开放
- `['publickey','password','keyboard-interactive']` → 还开放交互式

## 关键优势（为什么优于 ssh -vv / sshpass）
1. **不投递任何凭据** —— 不产生 `/var/log/auth.log` 的 `Failed password` 记录
2. **不消耗失败计数** —— 不触发 `MaxAuthTries`、不进 fail2ban 的失败窗口
3. **单次连接定论** —— 不需要像 `ssh -o PreferredAuthentications=password` 那样把 password 方法试一遍
4. **精确到方法级** —— 读的是服务器声明，不是客户端推断

## 代码
```python
import paramiko, time

def auth_methods(host, port, user, timeout=10):
    """返回 (allowed_types, server_banner)；口令面关闭时 allowed_types 恒为 ['publickey']"""
    t = None
    try:
        t = paramiko.Transport((host, port))
        t.start_client(timeout=timeout)
        try:
            t.auth_none(user)
            return ("AUTH_NONE_SUCCEEDED", t.remote_version)   # 极罕见：无认证即可登录
        except paramiko.BadAuthenticationType as e:
            return (e.allowed_types, t.remote_version)
        except paramiko.AuthenticationException as e:
            return (f"AuthenticationException: {e}", t.remote_version)
    finally:
        if t: t.close()

for u in ("root", "ubuntu", "deploy"):
    print(u, auth_methods("TARGET_IP", 22, u))
    time.sleep(1.5)
```

## 判读
| allowed_types | 结论 | 下一步 |
|---|---|---|
| `['publickey']` | 口令面不存在，弱凭据验证方向直接关闭 | 转向找私钥（文件读/备份泄露/横向） |
| 含 `password` | 口令面开放 | 才进入组织材料派生弱凭据矩阵 |
| `AUTH_NONE_SUCCEEDED` | 无认证登录（极端配置错误） | 立即只读取证并报 critical |

## 交叉验证
与 openssh 客户端结果对齐：
```
ssh -o BatchMode=yes -o PubkeyAuthentication=no \
    -o PreferredAuthentications=password -o ConnectTimeout=8 root@TARGET
# 输出 "Permission denied (publickey)."
# 且 debug 行 "Authentications that can continue: publickey"
```

## 反面提醒
阴性（只认 publickey）**不代表这台机器打不下来** —— 它只说明口令通道不存在。
真正的落地路径是拿私钥：目标应用的本地文件读取原语、备份/源码泄露里的 `id_rsa`、
日志投毒、或者是同 operator 姊妹主机上的 `authorized_keys` 复用。
把「publickey-only」当成「该主机已排除」是常见的判断错误。