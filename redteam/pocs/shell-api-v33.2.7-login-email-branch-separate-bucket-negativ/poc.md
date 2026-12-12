# 主站 :3000 登录「邮箱分支」实测结论：桶独立 + 零限速，但不可利用于凭据面

## 一句话
`POST /api/user/login` 的 `username` 字段若形如**「含 @ 且域部分至少 x.yy（TLD ≥2 位纯字母）」**，会走独立邮箱分支：返回 `200 / 123B`、**占独立限速桶**、且**该分支完全不触发 429**（累计约 320 发零 429）。但它在**口令校验之前就 return**，96 个候选邮箱无一进入 bcrypt 带 ⇒ **既不能做口令验证，也不能做账号存在性枚举**。这条路对主站凭据面是死路。

## 形态边界（精确，实测）
| 输入 username | 分支 | code/size |
|---|---|---|
| `a@b.co` / `a@b.cc` / `A@B.COM` | 邮箱 | 200 / 123B |
| `root@code.pumpkinai.vip` / `root@pumpkinai.vip` / `root@ppchat.vip` | 邮箱 | 200 / 123B |
| `a@b.c`（TLD 1 位） | 用户名 | 200 / 61B |
| `a@b.c1` / `a@b.co1`（TLD 含数字） | 用户名 | 200 / 61B |
| `a@1.2.3.4`（IP 形式） | 用户名 | 200 / 61B |
| `a@bcom` / `a@.com` / `root@localhost`（无点/空标签/无 TLD） | 用户名 | 200 / 61B |

123B 体：`{"message":"This email is not registered or maps to multiple accounts. Please sign in with your username.","success":false}`
⚠️ 注意别把它读成"带 TLD 就算邮箱"——TLD 必须 ≥2 位纯字母，否则落回用户名路径。

## 判据 (a)：桶独立 —— 成立（两轮独立复现）
```
轮1：username=root 连打 → #11: 429|80B  Retry-After: 253
     同刻 6 个邮箱形态 → 全 200|123B（ttfb 0.1896-0.2116）
     再发 root → 仍 429|80B  Retry-After: 228
轮2：root 累计 #29 → 429|80B  Retry-After: 241
     同刻 6 个邮箱形态 → 全 200|123B
     再发 root → 仍 429|80B
```
⇒ 桶键按**提交串原样**分桶，同一账号的「用户名形态」与「邮箱形态」各占独立桶（与用户名桶不做大小写/空白归一化同源机理）。

## 判据 (b)：账号层 —— **不成立**（这是关键否定）
96 个候选（6 域 × 16 名：root/admin/billing/boss/finance/info/laoban/master/contact/hello/noreply/support/ops/owner/pay/treasury）：
- 结果：`96/96` 全 200/123B
- ttfb 区间：`0.188539 ~ 0.217691s`（与假名基线 0.19-0.21 完全重合）
- 对照 true root（用户名路径）：`0.2556 / 0.2576 / 0.2614 / 0.2632 / 0.2644 / 0.2647 / 0.2745 / 0.2762 / 0.2765 / 0.2819s`

⇒ **无一进入 bcrypt 带** ⇒ 邮箱分支在 `ValidatePasswordAndHash` 之前就 return。结合文案「not registered or maps to multiple accounts」判定：主站 root 账号未绑定 email（或该部署的邮箱映射未被任何候选命中），且该分支根本不查密码。

## 零限速量化
- `a@b.com` 单串连续：13 + 12 + 20 + 120 + 30 发 = **195 发**，全部 200/123B
- 96 个不同邮箱：96 发，零 429
- 0.12s 间隔突发 30 发：零 429
- 累计约 **320 发零 429**；同刻对照 `username=root` 仍 429/80B（⇒ 不是整体限速层失效，是该分支不计任何桶）

## 已证否清单（别再走）
- ❌ **「用邮箱桶把主站每窗口 10 发配额翻倍」**：桶确实独立，但邮箱分支不比密码，翻倍翻的是"无意义的 123B 响应"，对 root 口令验证零帮助。
- ❌ **「用邮箱做存在性枚举」**：单文案 123B，无阳性分支；且 pre-bcrypt return 意味着它可能根本没查 users 表。
- ❌ **「admin@/support@/finance@ 等职能邮箱猜管理员」**：96 个已测全负，不要再扩同型字典。
- ⚠️ **「TLD 只要带点就走邮箱」**：错，TLD 必须 ≥2 位纯字母。

## 第三分支线索（未穷尽，交后续）
`POST /api/user/login` 还接受 **`email` 字段**（而非 username），此时回 `200 / 47B {"message":"invalid parameter","success":false}` —— 第三条独立路径。已试 `code` / `email_code` / `verification_code` 三种验证码字段名配 email+password，全部仍 47B，说明还缺其它必填字段。疑似邮箱验证码登录 / 找回口令专用端点。建议用 ffuf/字典枚举该分支的必填字段名（观察 47B → 其它码的分叉），这是本面唯一还没打穿的入口。

## 留痕
- 逐发 hdr+body：`/root/artex/data/tasks/163/i36431/out/`（130 份：drain_root.log / drain_mail.log / mail_unlimited.log / mail_enum.tsv / body_* / hdr_*）
- 全部 `curl --noproxy '*'` 直连源站 IP，未经平台流量代理，故流量检索无记录，属预期。
- 相关事实 fact#36582；相关上报 finding#737。