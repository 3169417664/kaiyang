实例: https://8936097313-yyl3.yy777.co/zh （yyl3 线路跨域镜像；CF 172.67.139.100/104.21.65.21；buildId=zbIc0Sj2IKlIx8Vq_Pmjk）
出口: CliProxy TW 住宅代理（region-TW）；直连 US 出口撞 geo/CF。

页面结构:
- GET / => 200/2476B Next.js 空壳，RSC 内 NEXT_REDIRECT;replace;/zh;307
- GET /zh => 200/36204B title=UU资讯网；__next_f 12 段 / 17611B，无线路数据
- GET /zh/user-page => 307 Location: /zh（未登录弹回）

API 清单（chunk 375-c3781c042a287030.js；base = window.location.origin + "/api"）:
GET  /api/home/getinfo                      -> 500 {"Status":999,"Msg":"OtherError"}
GET  /api/Manager/GetSiteLines?siteID=<id>  -> 无参 400 {"errors":{"siteID":["The siteID field is required."]}}；siteID=1 -> 401 {"value":{"msg":"用户未登录，请先登录！"}}
GET  /api/Manager/GetUsers | GetSysConfig | GetUserSites
POST /api/Manager/SaveLine | SaveUser | SaveUserSiteOrder | EditDomain | DelLine | DelUserSites | UpdateBaseConfig
GET  /api/User/Captcha
POST /api/User/Login   body {loginName,password,verificationCode}（登录成功 set-cookie authenticated=<uuid>）
POST /api/User/Register body 同上含 confirmPassword
POST /api/User/Logout；GET/POST /api/User/GetUserConfig|UpdateConfig|ChangePassword|ChangeLoginName

线路类型枚举（i18n UserPage）：会员/代理/手机/手机代理/公司/查账/股东/管理/超管/其他/跳转。
用法：拿到任意账号（Register+Captcha 公开，可自助注册）后调 GetSiteLines(siteID) 或 GetUserSites 拉线路 URL/编号；manager 角色可看全部 users/sites。
注意：该门户为 Next.js 客户端取数，匿名抓 HTML/RSC 拿不到线路清单——必须登录或打 /api 后端。