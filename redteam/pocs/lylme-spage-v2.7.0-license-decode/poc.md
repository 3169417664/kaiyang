# LyLme Spage v2.7.0 授权层(include/include.php)完整解码 + 授权码伪造

## 解码管线（对任意 LyLme v2.7.0 站点通用）
```
第1层(函数 vnvmbr): b64dec($blob1) → XOR(b64dec('I2siTF5BVilvL1xWZlQ7SA==')) → gzinflate
第2层(顶式):       rot13($blob2) → b64dec → XOR(b64dec('YztETnw9KFVCMUYtUFQ6LXpRVlhuLVtc')) → gzinflate
第3层:            b64dec($blob3) → XOR('2cNDLPnk_>a9') → XOR('IZV253f@=A&<B>dV') → b64dec → gzinflate → 明文
```
★ 此前多次失败的根因：第2层 base64 文本必须【先 rot13 再 base64_decode】（第1层没有这步），解码器：/opt/artex/runs/lylme_license_decode.py

## 解出的核心逻辑
- 授权码生成式: `_auth_digest() = strtoupper(substr(md5("nimda" . 域名), 0, 16))`（nimda=strrev("admin")，域名=siteurl(2,2)）
- -2 授权门只覆盖 3 个脚本(ajax_theme/ajax_apply/ajax_link.php)，豁免口: `?submit=check_update` 直接跳过门（实测仍需 islogin）
- check_b IPv4 豁免: siteurl 是合法 IPv4 时授权恒真（hostmode=1 时 Host 头可控，hostmode=2 时 SERVER_NAME 固定不可控）
- `console=update`（无鉴权）→ GET cdn.lylme.com/api/update → `_up_guard`: 响应含 d 且站内 c 为空 → saveSetting('c', d) 写库；status=VIOLATION → DROP 全部表+覆写 index.php 自毁（勿触发）
- `console=list`（无鉴权）→ web_list_info() 全站链接导出
- 授权码补写入口: admin/license.php?set=save POST licensecode/hostmode（需登录）

## 打法
1. 目标域名 D 的合法授权码 = `md5("nimda"+D)[:16].upper()`
2. 拿到后台凭据 → license.php?set=save 写入 → 全部 -2 授权门解除 → ajax_link.php 全功能可用
3. 无凭据时: `?submit=check_update` 绕 -2 门（仅探活/过 license 层，islogin 仍在）