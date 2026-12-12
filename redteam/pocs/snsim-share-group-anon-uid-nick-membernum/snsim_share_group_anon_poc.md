# snsim 群/频道邀请分享页匿名读取（Futu/moomoo IM）

## 结论

snsim（承载 FT 私有协议 `FTCmdImCommand.PersonSearchItem` / `user_profile.GetUserPhoneReq` 的 IM 后端）
**不是纯私有 TCP 协议栈**：它的 `/share/*` 是已注册的匿名 HTTP 业务面。

- `GET /share/group/{shareId}?lang=zh-cn` → 200 SSR HTML，`window.__INITIAL_STATE__.shareInfo` 含：
  `groupId` / `name`（群名）/ `memberNum` / `ownerInfo{uid,nick}` / `shareUserInfo{uid,nick}` / `shareId`，
  另有头像 URL 内含 uid 路径；同一响应中出现 **2 个不同用户 uid**，`isLogin:false`。
- `GET /share/channel/{id}?lang=en-us` → 路由同样注册；ID 失效时返回业务 404 页
  `<title>The original article has been deleted.</title>`（约 6.7KB）。
- `GET /` → 404，`X-Futu-Errinfo-Code: -12003`（fgw 未注册路由），这是网关层拒绝，不代表业务面不存在。

## 定级与边界

- **low**：该页不含手机号 / 邮箱，属产品设计上公开的群邀请落地页。
- 未做的事（别当成已验证结论）：未枚举 shareId；shareId 是否可枚举、是否存在配套的群资料/成员 API 均未验证。
- 复用价值：作为 snsim 族「匿名 HTTP 面」的入口判据，以及区分 fgw 路由级 404（-12003）与业务级 404（真页面）的方法。

## 前置条件

- 目标：snsim 族域名（`snsim.futunn.com` / `snsim.moomoo.com` 等）。
- 无需 Cookie / 登录态 / App IM 会话。
- 一个 shareId 即可；可取自 App dex 静态字符串，例如：
  `futunn://im/inviteToGroup?inviteUrl=https%3A%2F%2Fsnsim.futunn.com%2Fshare%2Fgroup%2F<SHARE_ID>`

## 请求

```http
GET /share/group/<SHARE_ID>?lang=zh-cn HTTP/1.1
Host: snsim.futunn.com
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36
```

```bash
curl -sS -k --noproxy '*' -D share.hdr \
  -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36' \
  'https://snsim.futunn.com/share/group/<SHARE_ID>?lang=zh-cn' -o share.html
```

## 响应特征（形状）

```http
HTTP/1.1 200 OK
Server: fgw_web_conn/1.2.0
Content-Type: text/html; charset=utf-8
Content-Length: 7387
```

```js
window.__INITIAL_STATE__ = {
  "shareInfo": {
    "groupId": "<GROUP_ID>",
    "name": "<GROUP_NAME>",
    "memberNum": 11,
    "ownerInfo":    {"uid": "<UID_A>", "nick": "<NICK_A>"},
    "shareUserInfo":{"uid": "<UID_B>", "nick": "<NICK_B>"},
    "shareId": "<GROUP_ID>"
  },
  "isLogin": false
}
```

（实测样本中 uid 为 1.2e7 / 3.1e7 量级的两名不同用户，昵称已脱敏。）

## 解析片段

```python
import json, re
h = open('share.html', encoding='utf-8', errors='replace').read()
m = re.search(r'window\.__INITIAL_STATE__\s*=\s*(\{.*?\})\s*;?\s*</script>', h, re.S)
d = json.loads(m.group(1))
si = d.get('shareInfo', {})
print({
    'groupId': si.get('groupId'),
    'name': si.get('name'),
    'memberNum': si.get('memberNum'),
    'owner': si.get('ownerInfo'),
    'sharer': si.get('shareUserInfo'),
    'isLogin': d.get('isLogin'),
})
```

## 判据

命中需同时满足：

1. HTTP 200，`Server: fgw_web_conn/1.2.0`，`Content-Type: text/html`；
2. body 内存在 `window.__INITIAL_STATE__`，且 `shareInfo` 给出 groupId/群名/memberNum；
3. `ownerInfo.uid` 与 `shareUserInfo.uid` 为两个不同用户，`isLogin` 为 false（确证匿名）。

对照实验（区分路由层与业务层）：

```bash
curl -sS -k --noproxy '*' -D - 'https://snsim.futunn.com/' -o /dev/null
# 404 + X-Futu-Errinfo-Code: -12003  → fgw 未注册该路由

curl -sS -k --noproxy '*' 'https://snsim.moomoo.com/share/channel/<ID>?lang=en-us' | head -c 500
# 业务 404 HTML「The original article has been deleted.」 → 路由存在，仅资源失效
```

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 404 `{"code":-12003,...}` | 打了根路径或未注册路由；必须带完整 `/share/group/{id}` |
| 业务 404 页「The original article has been deleted.」 | shareId 失效/不存在，路由本身是通的，不要判成阴性 |
| 502 / 响应被改写 / 超时 | 走了本机或平台代理；curl 用 `--noproxy '*'`，requests 用 `trust_env=False` |
| 404 或落到别的站点 | Host 用错；snsim 族多域名，需与 inviteUrl 中的 Host 一致 |
| 页面无手机号/邮箱 | 预期行为；这是公开邀请页，PII 需转向 `user_profile.GetUserPhoneReq` 私有协议通道 |

## 原始证据（已脱敏）

- `GET https://snsim.futunn.com/share/group/<SHARE_ID>?lang=zh-cn` → 200 / 7387B / `Server: fgw_web_conn/1.2.0`；
  `__INITIAL_STATE__.shareInfo.memberNum=11`，`isLogin=false`，2 个不同 uid + 昵称。
- `GET https://snsim.futunn.com/` → 404 `{"code":-12003,"trace_id":"<REDACTED>"}`。
- `GET https://snsim.moomoo.com/share/channel/<ID>?lang=en-us` → 404 业务页 / 6720B。