# Chatwoot 4.18 widget 联系人接管 ≠ 历史会话读取

## 结论
两条已确认的接管链（`PATCH /api/v1/widget/contact/set_user {identifier}` 无 HMAC；`PATCH /api/v1/widget/contact {email}` 按邮箱合并）**只能改变 contact_id 绑定，不能读取该联系人既有会话/消息**。

## 实测（support.ex5.com，Chatwoot 4.18.0，自建双联系人）
- A：contact 11261，conversation 34，消息 936/937（唯一标记）。
- B：新 token，自身 contact 11262；`set_user {"identifier":A_ident}` → 200 `{"id":11261,...}`（接管成立）。
- C：新 token，自身 contact 11263；`PATCH /contact {"email":A_email}` → 200 `{"id":11261,...}`（合并成立）。
- 读出判据全部阴性：
  - `GET /api/v1/widget/messages` → `{"payload":[]}`（B、C 皆然）
  - `GET /api/v1/widget/conversations` → `{}`
  - `GET /api/v1/widget/messages/936` → 404
  - `GET /api/v1/widget/conversations/34` → 404
  - `GET /messages?conversation_id=34` → `{"payload":[]}`
- A token 同期仍能读到 conv 34 的 936/937。
- B 以接管身份 POST 消息 → msg 938，`conversation_id=35`（新建会话），sender 回显 contact 11261 的 email/name。

## 根因（v4.18.0 源码）
`app/controllers/api/v1/widget/base_controller.rb#conversations`:
```ruby
if @contact_inbox.hmac_verified?
  verified_contact_inbox_ids = @contact.contact_inboxes.where(inbox_id:..., hmac_verified: true).map(&:id)
  @conversations = @contact.conversations.where(contact_inbox_id: verified_contact_inbox_ids)
else
  @conversations = @contact_inbox.conversations.where(inbox_id: ...)
end
```
`contacts_controller#set_user` 仅当 `should_verify_hmac?`（identifier_hash 非空或 hmac_mandatory=true）时才 `@contact_inbox.update(hmac_verified: true)`。hmac_mandatory=false 且无 identifier_hash 时攻击者 inbox 永远 hmac_verified=false，读取范围恒为自己 source_id 的 contact_inbox。合并只改 contact_id，不迁移 conversation。

## 影响口径（不要把它写成“读到了他人会话”）
- 冒充该联系人发起新会话（客服侧看到受害者 name/identifier/email）。
- 只知 identifier 时，POST 消息的响应 sender 字段回显该联系人既有 email/name/phone（资料泄露，量级小）。
- 可改联系人资料（name/identifier/email），可剥夺其邮箱。
- 不能读历史会话。

## 条件性升级路径
若 `web_widget.hmac_token` 泄露（或 hmac_mandatory 环境），攻击者把自己的 contact_inbox 置为 hmac_verified=true，则源码分支 1 会聚合 `@contact.conversations` 中所有已验证 inbox 的会话 → 此时接管可读历史。本目标：带随机 identifier_hash 的 set_user → 401 HMAC failed；`/api/v1/widget/config` → 404，无 hmac_token 暴露面。

## 复核脚本要点
1. `GET /widget?website_token=<T>` 取 `window.authToken`。
2. A：GET /contact 取 id → PATCH /contact 设 identifier/email → POST /messages 两条标记。
3. B/C：新 token 分别 set_user(identifier) 与 PATCH(contact email)，各查 GET /messages、/conversations、/messages/<A_msg_id>、/conversations/<A_conv_id>。
4. 判据：payload 为空/404 即判否；A token 仍可读则确认数据未被转移。