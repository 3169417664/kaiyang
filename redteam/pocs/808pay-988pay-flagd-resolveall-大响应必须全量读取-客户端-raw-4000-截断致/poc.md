# 808Pay/988Pay flagd ResolveAll 大响应坑与 ps.dckjwang.cn 实测

## 坑（优先看这条）
自研 enc_client 的 `request()` 里 `out["raw"]=raw[:4000]`，把 8KB+ 的 ResolveAll 响应截断后再 base64/AES-GCM 解密 → 报 `Error('Incorrect padding')`，看起来像"解密失败/方法不通"，实为截断。判据：响应 200、rawlen 恰好 4000、declen=0。处置：改用不截断的 `raw_send()` 读完整 body（本目标 11666B / 11814B）再解密。

## ps.dckjwang.cn 实测（task#36 / finding 634）
- selector `2:808` → 200，flagCount=52，variant=LineGroup-32，dnsId=42261，goflyCode=8a85f2f900c64a639c2d1c95c027aaa4，endpoints 25，oss 3（cloudfront/阿里云/腾讯云 cfg/2/2.json）。
- selector `3:988` → 200，flagCount=54，variant=LineGroup-33，dnsId=38088，goflyCode=01bfc0f7285e4c3888447d8500db12e8，endpoints 20，oss 3（cfg/3/3.json）。
- switchPassword="147258"（两组一致）；tester_toolbox_config.accounts=["abc111","abc888"]；app_log_viewer_config.usernames=["abc111","xiaowu2199","xiaowu2198"]；这些账号 check_username 匿名返回 data:false（已注册）。
- server_down_load_config → chat8.kjowa.com/chat/index?channelId=a3ba95de…（808）与 chat9.zlyscw.cn/chat/index?channelId=2eea63fb…（988）；sale_alert_warn_video_notice.url=https://app.weiengd.com/public/sell.mp4。
- selector 矩阵：134 组合（tenant 2/3 × 品牌 808/988/888/999/666/818/1000/100/200/500 + tenant 4..60 ×808/988）仅 2:808、3:988 非空，131 个空 flags，1×521 限流；空 selector → 400 invalid_argument "selector cannot be empty"；`1:808` → 200 {"flags":{}}。
- flagKey 词表 50 键全 404 {"code":"not_found","message":"Flag not found"}（ResolveAll 已给全量，无隐藏键）；WriteFlag → 404 page not found（只读）。
- 消费点：switchPassword 在 224 个 Web chunk 中零引用；hint `func_switch_config` 中旧值 112233 ≠ 运行值 147258，说明 hint 是人工文本、以 flag 为准。