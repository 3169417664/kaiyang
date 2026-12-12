## 目的
jiejie.fm 主站仅是导航壳，真实攻击面藏在多级跳转后。本条目记录从主站到真实内容端（H5/APP/API）的完整入口枚举方法，供同类「色流/分发站群」复用。

## 跳转链（逐级真实回显）
1. 主站：GET https://jiejie.fm/ → 200 静态 HTML，内嵌 5 个 CloudFront URL + 5 个备域
   - CloudFront: d2d6sxm4kinuke / d1g2obrsnkt9m8 / d163ufowvm0sz8 / d3w20wce6ka3do / d16szfq8vcycv8 .cloudfront.net
   - 备域: jiejie.live / jiejie.tips / mmbky01.com / mmbky02.com / mmbky03.com（均 Cloudflare）
2. CloudFront 跳转页：200 内 HTML 302→ .vip 跳转域（eqqm.dmmviheuuf.vip / sdelgy.sotbbublib.vip / olnnmz.xzclwgczxs.vip 等），响应内注释 data-id=UUID_时间戳_来源IP
3. .vip 跳转页：再 302→ 落地页 uzmbxh.sotbbublib.vip；落地页 HTML 用 document.write(hex2bin('...')) 隐藏正文，tools.js 里 hex2bin() 用 TextDecoder 解
4. 落地页配置：bootLandingSDK({appId:"JHA-056", channel:"", landing_page_id:"B", trace_id:"b39427e4d48262aa"})

## 入口枚举（判据=回显）
- GET /android → 302 /023b72/android/<时间戳>.apk（约 29MB，content-type application/vnd.android.package-archive）→ 直接拖 APK 逆向
- GET /ios → hex2bin 页面；GET /ios.mobileconfig → text/xml plist，关键字段：
  - PayloadIdentifier = app.<org>.web-clip（泄露组织域，本例 mmbukyi857.org）
  - WebClip URL = https://h5k.lynznoaihe.com/line?dc=&tid=<tid>（真实 H5 内容端）
  - ConsentText 内带「永久地址」域名（本例 dnc93cer.0v2zng-t1t1.icu，属 T1 广告联盟 *.icu 域群）
- H5 端：h5k.lynznoaihe.com 302→ h5.hpdjbqhjec.com（真实 H5，配合库内 jj_client.py 打 API）
- 落地 SDK 上报：/api/eventTracking/report.json、/api/eventTracking/batchReport.json（在 .vip 静态域 404，事件上报由 dapi.*.icu 承接，见库内事件追踪条目）

## 失败常见原因
- CloudFront/.vip 跳转页可能按 UA/IP 轮换，同一 URL 多次访问跳转目标不同
- .vip 静态域仅做跳转/静态资源，别在它上面找 API（404），真实 API 在 H5 端 + dapi.*.icu + T1 广告后台
- 落地页正文被 hex2bin 包裹，直接 grep 拿不到链接，先解码