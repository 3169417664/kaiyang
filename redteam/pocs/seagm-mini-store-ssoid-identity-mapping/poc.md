复现（Python）：
  PUB = load_pem_public_key(open('mini_pub.pem','rb').read())
  code = b64(PUB.encrypt(f'{ssoid}|{int(time.time())}', PKCS1v15))
  POST https://mini.seagm.com/api/store/current-user
    Origin: https://mini.seagm.com
    App-Version: 2.1.8
    M-Store: oppo-thb        # 必须 loginType=auth
    Device-Id: <随机 uuid>   # token 与该值绑定
    Content-Type: application/json
    {"code": code}
  → 200 {"data":{"store":{"loginType":"auth"},"user":{"id":...,"username":...,"is_auth_login":1,"token":"<uuid>"}}}

判据：
  - 未知 ssoid → 新建 U_* 账号（服务端按 (store,ssoid) upsert，不校验格式）
  - 命中真实记录 → 返回真实 username（如 7056558→OPPO-TH-New/uid 620433、7073918→uid 629542）
  - token 错 Device-Id → 401004 "Account has been logged in at other device"
  - 真实编号来源：pay.seagm.com /select 页面 window.clientData 的 user{id,name}
已知边界：真实 merchant 账号在 mini 的 order-list/get-invoice-list/get-receipts/get-invoice-info 全空；32 位真实 ssoid 样本未获得，真实买家账号数据面待复核。