【用途】打 mm555.co 白标族管理后台（/Member/AjaxLogin 协议）时，判定「IP 白名单豁免账号 vs 口令层」的分层证据法 + 凭据候选阴性收口记录，避免重复喷洒已证伪的口令。

【前置】① 管理线域名/IP 可达（本例 <管理线A> 与 <管理线B>）；② Python3 + ddddocr（四码 OCR）；③ pycryptodome（RSA PKCS1_v1_5）；④ 多出口代理池（TW 出口），每发随机新 sid 换出口；⑤ 本机有系统代理时 requests 必须 trust_env=False（否则代理页造假 200）。

【协议复刻流程（i2944）】
1) GET /Free/VCode → ddddocr 识别四位验证码
2) GET 登录页 → 正则取 textarea#pubkey 的 RSA 公钥
3) 密码用公钥 PKCS1_v1_5 加密
4) POST /Member/AjaxLogin，体：account/password(加密后)/code/mfacode
5) 失败不重试（仅 OCR 失败或 403 黑名单页时换 sid 重取码重打）

【分层硬判据（本例 8 发实测）】
- 49B body {"State":-1,"Msg":"用户名或密码不正确!"} → 请求已过 IP 白名单层 + 过验证码层，只卡在口令比对。账号存在与否不区分（同一句话）。
- 39B body「登入的IP无效!」→ 卡在 IP 白名单层，账号根本进不到口令比对。
- 8/8 全 200/49B（bitop、booan 两账号 × 两条管理线，每发独立 sid+独立出口）→ 坐实这两账号是白名单豁免账号（不依赖出口 IP），只卡口令层 → 后续只需纯口令喷洒，换 IP 无意义。

【本次候选全 miss 记录（勿再重复喷洒）】
- bitop/a12345678 miss；bitop/As123123q1 miss；booan/a12345678 miss；booan/As123123q1 miss（含补发）。零 State:1，/System/SysConfig 连接串与 /System/Index 上传面均未解锁。

【失败常见原因】
- OCR 识别错 → State=5「验证码错误」，换 sid 重取码
- 出口 IP 落黑名单 → 403 黑名单页，换 sid/出口
- State=1007 → 登入的IP无效，白名单层拦截，先找豁免账号或换白名单内出口
- State=-1 → 已过前置层，纯口令错