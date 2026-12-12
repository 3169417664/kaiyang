验证命令（三件套）：
1) curl -sk --noproxy '*' --resolve f.sdyck.com:443:107.174.47.220 https://f.sdyck.com/shopApi/system/config -o src.json -w '%{http_code} %{size_download}\n'
   → 200 2767（与 CF 侧 2777B 仅差 logo/favicon 绝对路径与 site_close_tip 文案）
2) curl -sk --noproxy '*' --resolve f.sdyck.com:443:107.174.47.220 https://f.sdyck.com/shopApi/foo/bar
   → {"code":0,"msg":"mock: unknown endpoint \/shopApi\/foo\/bar","time":...}
   对照真实目标：https://f.sdyck.com/.well-known/..%2fshopApi/Common/captchaStart → {"code":1,...,"img_url":...,"ip":"154.222.21.92"}
3) curl -sk --noproxy '*' --resolve f.sdyck.com:443:107.174.47.220 https://f.sdyck.com/ /robots.txt /install/ /index.php
   → 全部 200 636B 同 md5 SPA 壳 <title>唯一飞机售后</title>，内嵌 <iframe id="__c2frame" src="https://c2.shenma.my/s/7614038513">
主机暴露面：22 OpenSSH 9.6p1 Ubuntu-3ubuntu13.20、80 nginx 404、443/8080 同一 mock PHP 8.3.6；21/3306/6379/8888/9000/8000-8100 全 filtered/closed，无面板。
结论：该 IP 与 f.sdyck.com 生产实例无代码同源性，直连它绕开 CF 也拿不到 admin bundle / adminApi 85B 语义；不要再拿它做源站回验。