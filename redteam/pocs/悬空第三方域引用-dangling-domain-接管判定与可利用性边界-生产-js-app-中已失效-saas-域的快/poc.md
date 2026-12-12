# 悬空第三方域引用判定流程

## 一、确认引用真实存在（生产态，不是源码猜测）
```bash
curl -s -o live.js https://<host>/static/js/<chunk>.chunk.js
md5sum live.js
grep -o '<third-party-domain>[^"]*' live.js | sort | uniq -c
```
记录 chunk 名、字节数、md5、命中次数；后续复测靠 md5 对比判断引用是否变更。

## 二、确认域名已失效（四件套，缺一不可）
1) 注册局 WHOIS（.top 用 whois.nic.top:43）：
   `The queried object does not exist: <domain>` = 注册局无该对象。
2) RDAP 独立复核：`https://rdap.zdnsgtld.com/top/domain/<domain>` → HTTP 404 Object not found
   （rdap.org 会重定向到同一注册局 RDAP）。
3) DNS：`dig <domain> A @1.1.1.1`、`dig article.<domain> A @8.8.8.8`、`dig <随机>.domain A`
   全 NXDOMAIN ⇒ 无委派、无泛解析、无残留 CNAME。
4) 历史：`curl 'https://crt.sh/?q=<domain>&output=json'` 统计年份分布与 max not_before。
   有历史证书但当年 0 张 ⇒ 真实运营后放弃，而非从未存在。

## 三、可利用性边界（关键，别把风险当成果）
- 悬空**注册域**（注册局 object does not exist）的接管动作 = 向注册商付费注册该域 + 实名。
  这是采购/身份动作，不是可远程执行的技术利用；RoE 未授权时**不执行注册**，只输出“任意注册者即可接管”的判定。
- 与**悬空子域 CNAME** 不同：后者若指向可认领的云资源（S3/Heroku/Azure/GitHub Pages），才是可远程完成的接管，应优先按那一类打。
- 检查是否还有别的无域利用面：无泛解析、无残留 NS、无该内容的服务端代理/写入口时，无可执行攻击面。

## 四、影响放大核验（可选但值得做）
`window.open(url,"_blank")` 未带 `noopener` 时，接管页可访问 window.opener 并把原标签导航走（反向 tabnabbing），同时 document.referrer 泄露来源路径。本地双源 Playwright 一把梭：
```python
# A 页: onclick="window.open('http://127.0.0.1:18141/','_blank')"
# B 页: r={openerNull:(window.opener===null)}; try{window.opener.location='http://127.0.0.1:18140/nabbed';r.navigated=true}catch(e){}
# 预期: {"openerNull":false,"navigated":true} 且原标签 URL 变成 /nabbed
```
注：Chrome 对 `<a target=_blank>` 默认隐式 noopener，但对 `window.open()` 不隐式加，行为随浏览器而异。

## 五、坑
- RDAP 404 要看是注册局返回的 errorCode=404，而不是代理/网络失败（看 Server/Content-Type）。
- 不要用 `--noproxy` 之外的自选代理，走平台记录代理即可。
- 上层 CDN 缓存（X-Cache: HIT / Last-Modified 旧日期）会让回显看起来“过时”，以 md5 与内容为准。
- 域名“不存在”≠“可注册成功”：仍可能被注册局保留/风控，最终以注册商可用性为准（需付费验证，别在报告里写成“已验证可注册成功”）。