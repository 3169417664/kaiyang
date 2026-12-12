见 /opt/artex/data/sessions/conv-1044/clickjack_accept_full.py：
- 攻击者 A 先 POST /chat/u/friends/requests {targetTenantUserId:B} 造 PENDING；
- 攻击页：iframe src=https://target/chat-room/ opacity .999 + 覆盖层 pointer-events:none；
- 第 1 击：对准 .conversation.pinned-invite 打开 Invites；第 2 击：对准 button.accept；
- 复核：GET /chat/u/friends/requests（status ACCEPTED）、GET /chat/u/friends（双向新好友）。