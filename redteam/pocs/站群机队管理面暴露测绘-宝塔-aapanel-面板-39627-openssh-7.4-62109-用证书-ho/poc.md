# 站群机队管理面暴露测绘（宝塔面板 :39627 + OpenSSH :62109）

## 前置条件
- 授权范围内可直连目标 IP；本机有 HTTP 代理时必须 `--noproxy '*'`。
- 零凭据；不需要任何绕过手段。
- 机队分布特征：多个 /24 带（本例 154.199.40/44、154.83.232、156.249.232、156.253.40、45.204.168/232/236）内 `.98-.126` 连续主机位，共 232 台。

## 0. 全端口基线
```
nmap -sS -Pn -n --min-rate 400 --max-retries 1 -p- 154.199.40.110
```
回显（实测）：
```
80/tcp    open  http
443/tcp   open  https
888/tcp   open
39627/tcp open
62109/tcp open
Not shown: 64524 filtered ports, 1006 closed ports
```
另抽 154.199.40.100、154.83.232.98、45.204.236.110 结果相同。
判据：除 80/443/888（业务/宝塔默认）外，仅多出 39627、62109 两个管理端口，全端口无其它服务。

## 1. 面板识别（宝塔/aaPanel，安全入口已启用）
```
curl -sk --noproxy '*' -D - https://154.199.40.110:39627/
```
回显（实测）：
```
HTTP/1.1 404 Not Found
Server: nginx
Content-Length: 146
Set-Cookie: 970c03d981cf912b9a38fc0d6e298a69_ssl=; Max-Age=0
```
判据：404 + 146B + `Server: nginx` + `<32hex>_ssl` 清除 cookie = 宝塔/aaPanel 安全入口的伪 404 基线。
注意：这一现象**不是**"站点不存在"，别据此判死整台主机。

## 2. 证书指纹 → 克隆镜像判定
```
openssl s_client -connect 154.199.40.110:39627 </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -fingerprint -sha256
```
回显（实测）：
```
subject=CN = 154.83.232.98
sha256 Fingerprint=4B:06:7E:03:66:34:EC:AE:96:D2:90:1E:61:C4:19:92:03:C1:3F:3A:AC:6C:49:68:13:B8:3B:0C:63:53:55:D3
```
判据：CN 指向同带另一 IP（本机不是 154.83.232.98），说明面板用的是同一份拷贝出来的自签证书；4 台抽样 sha256 完全一致 ⇒ 同一镜像。

## 3. SSH 面
```
nc -w 5 154.199.40.110 62109 < /dev/null
# → SSH-2.0-OpenSSH_7.4

ssh -p 62109 -o PreferredAuthentications=none -o StrictHostKeyChecking=no root@154.199.40.110
# → root@…: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password,keyboard-interactive)
```
判据：`password` 出现在允许认证列表 ⇒ sshd 开放口令认证、且 root 可作登录名。这一步不投任何口令，仅取认证方式。

## 4. 机队归并（三指纹）
同时满足以下三条才判「同一克隆镜像」，之后所有结论可跨全带推演：
1. 面板自签证书 sha256 逐字节相同；
2. `ssh-keyscan -p 62109 <IP> | ssh-keygen -lf -` 主机密钥 md5 相同（本例 12 台跨 8 个 /24 全为 `1bf4af310d76c9a6930151e092d9c64b`）；
3. 面板 `Set-Cookie` 前缀相同（本例全部 `970c03d9…`）。

逐一核查结果：232/232 台 `https://<ip>:39627/` 均为 404/146 + `970c03d9` 前缀；232/232 台 62109 均为 OpenSSH 7.4 且开放 password 认证。

## 5. 规模复核
```
nmap -sS -p39627,62109 -iL band.txt     # band.txt = 232 个 IP
```
坑：经 CONNECT 代理探测会出伪阴性（本例首轮 11 台漏报，nmap 复核确认端口实际 open）。端口判定一律以应用层回包/nmap 复核为准。

## 6. 阴性结论（已验证不可行的路线）
- **安全入口绕过**：12 种规范化路径变体 + 3 个客户端 IP 头（X-Forwarded-For / X-Real-IP / Client-IP）+ 7 种 Host 变体，全部返回 404/146，无差异。入口不可绕，判据与背景见 kb 条目「宝塔/aaPanel 面板安全入口(admin_path)启用时的判死与唯一应用层通道」。
- **默认口令**：root/root、root/123456、root/admin、root/password 共 4 次 SSH 尝试全部 denied，单次约 2.0s、无渐进延迟，既无命中也未观察到速率限制线索。
- 本轮**未取得任何访问权限**；本条登记的只是已确认的暴露面事实与测绘方法，不代表可利用。

## 7. 后续杠杆 / 为什么这条值得留
- 232 台同一镜像 ⇒ 任一台上拿到的宝塔面板口令、站点配置或 SSH 凭据，可直接在整带做批量验证；反过来说，口令审计必须按「一套凭据打全带」设计，收益远高于单点。
- 先做三指纹归并再打，可把 232 台的工作量压到 1 台的探测 + 批量验证。
- 管理面（面板 + root SSH）直接暴露公网，本身即攻击面缺陷：应绑内网/加白名单/关 password 认证。

## 8. 失败时的常见原因
| 现象 | 原因 | 处理 |
|---|---|---|
| 一片 404/0 字节或返回代理页 | 走了 HTTP 代理，按 Host 分流 | 加 `--noproxy '*'` |
| 面板端口报 closed | CONNECT 代理假阴性 | nmap -sS -Pn 复核 |
| 把 404/146 当"没有服务" | 那是安全入口伪 404 | 按 §2 取证书确认面板存在 |
| 面板路径全一样长 | 安全入口生效，正常 | 走 §6，不要在路径上耗额度 |