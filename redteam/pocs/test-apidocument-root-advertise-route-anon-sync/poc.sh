# 根级 /advertise/** 独立路由（test-apidocument.devadcs01.top）

## 结论
源站 18.138.108.53 上，Host=test-apidocument.devadcs01.top 时 nginx 根级 /advertise/** 直通 ad-advertise-server：
- GET /advertise/v3/api-docs → 200 13722B AES-GCM 信封（解密 16 路径全量文档）
- GET /advertise/sync/deleteByStatus?status=-1|99 → 200 43B {"code":0,"msg":"操作成功"}（删除图片下载表写语义，匿名；只传不存在的 status 值）
- GET /advertise/sync/syncMerchantData → 200 62B code:-1（进业务层）
- POST /advertise/sync/getAdvertiseSupermarketList（enc({})）→ 200 44356B code:0，data 44315 字符（33236B 业务数据）
- POST /advertise/sdk/ad/request、/advertise/telegram/webhook/receive、GET /advertise/blog/home → 81B 密文解密 code:10 非法token
- /api/admin-api/advertise/sync/** → 404 原生 Spring Not Found（该 vhost 无网关路由）

## 判据
真路由 vs SPA 兜底：/advertise/v3/api-docs 与随机段 /zzrand12/v3/api-docs 响应必须不同。13 个共用 vhost 中仅 test-apidocument 不同；officialadmin.adcs02.top/test-adadmin/testofficialadmin.t1t1.com 均 200 4745B md5 f72318c4（SPA 兜底），test-officialadmin 5111B、test-officialauth 37705B、test-opsadmin 2397B、test-official 404 206540B、test-sspsdk/test-ssp-openapi 404 46B、test-opsapidocument 401、test-adopenapi 200 44B、nacos/jenkins 403 548B。

## 加密层
key=d406afdecabaa51bf1fe059e7f9bfdd1bc5290fe9cef69932d16fefeeb1dbb2a；body=base64(nonce12||ct||tag)，no AAD，Content-Type: text/plain；响应为 JSON 字符串包裹的 base64 密文（可能缺 = 填充）。

## 未测面
/advertise/blog/{urlSlug}/page、/blog/page、/blog/category/list、/help/search-index 可能匿名前台面；/advertise/sync/syncAdDataForFile（excel 导入）写语义需 multipart，未测。