## 矩阵结论（主机 × 路径 × 头 × 值 × 状态 × 体积 × 归一化 md5）

### A. 阳性对照：vault 源站 13.216.4.79 / GET /marketing_email_previews.json（200，body = 客户端 IP）
| 头 | 值 | code | size | body |
|---|---|---|---|---|
| （无） | - | 200 | 13 | 83.141.71.231 |
| CF-Connecting-IP | 198.51.100.77 | 200 | 13 | 198.51.100.77 |
| CF-Connecting-IP | 127.0.0.1 | 200 | 9 | 127.0.0.1 |
| CF-Connecting-IP | ::1 | 200 | 3 | ::1 |
| CF-Connecting-IP | 0.0.0.0 | 200 | 7 | 0.0.0.0 |
| CF-Connecting-IP | 10.0.0.1 | 200 | 8 | 10.0.0.1 |
| CF-Connecting-IP | not-an-ip（畸形） | 200 | 9 | not-an-ip |
| X-Forwarded-For / X-Real-IP / True-Client-IP / X-Client-IP / Forwarded / CF-Pseudo-IP | 198.51.100.77 | 200 | 13 | 83.141.71.231（md5 9f2fd47c 同基线，全无效） |

### B. Element 生产边缘 money.com @13.33.67.115（CloudFront：x-cache: Miss/Error from cloudfront，x-powered-by: Element，x-element-pm2-id: element03-1）
基线：/admin/ 200 132386B；/admin/api/、/element-api/、/_element/ 404 162374B；/internal /metrics /health /debug /status /templates /fragments /navigation /preview /collection /user/api/whoami /user/api/signin_state 全 301。
差分（6 路径 × 无头/CF-Connecting-IP:127.0.0.1/CF-Connecting-IP:104.16.0.1/XFF:127.0.0.1 = 24 发）：状态码、体积、归一化 md5 全同。/admin/ 132386B 全文归一化后唯一差异是每请求随机 svg filter uuid。

### C. staging.money.com / qa.money.com @13.33.67.115（Basic money:money）
4 路径 ×{无头, CF:127.0.0.1, XFF:127.0.0.1} 全 301，归一化 md5 三档一致（staging /admin/ 314bcf74；qa /admin/ 5599a017；staging /user/api/whoami/ 5975c8fd 等）。

### D. WP 侧（money.com 边缘）
/wp-json/wp/v2/users 404 114B；/wp-admin/ 404 555B；/wp-login.php 404 555B；/wp-json/ti-api/v1/posts 200 57106B —— 带 CF-Connecting-IP:127.0.0.1 后完全同。

### E. WP VIP 源站直连 money.com @192.0.66.23（server nginx, x-rq: hhn1, x-remembering）
/admin/ 302 → https://content.money.com/wp-admin/；/wp-admin/ 302 → https://content.money.com/wp-login.php?redirect_to=https%3A%2F%2Fmoney.com%2Fwp-admin%2F&reauth=1（x-redirect-by: WordPress）；/wp-json/wp/v2/users 404 114B；带/不带 CF-Connecting-IP:127.0.0.1 响应逐字节一致。

## 复跑命令
```bash
# 阳性对照（仅回显，不代表授权）
curl -sk --noproxy '*' --resolve vault.money.com:443:13.216.4.79 \
  -H 'CF-Connecting-IP: 127.0.0.1' https://vault.money.com/marketing_email_previews.json
# Element 差分（先取基线再换头，比较 status/size/归一化md5，别比裸 md5——页面含随机 uuid）
curl -sk --noproxy '*' --resolve money.com:443:13.33.67.115 -D - -o b1 \
  https://money.com/admin/
curl -sk --noproxy '*' --resolve money.com:443:13.33.67.115 -H 'CF-Connecting-IP: 127.0.0.1' -D - -o b2 \
  https://money.com/admin/
# 源站信任类测试必须直连 VIP 源站
curl -sk --noproxy '*' --resolve money.com:443:192.0.66.23 -D - -o /dev/null https://money.com/wp-admin/
```

## 不要重复走的路
- 别拿 13.33.67.115 当 money.com 源站做 realip/限流/XFF 类测试：它是 CloudFront 边缘，会缓存与改写，结论失真。
- 别指望客户端 IP 头打开 Element 的 /admin/ /admin/api/ /element-api/ /_element/ /templates /user/api/whoami：本靶标已实测全阴性。
- Element 的 admin 面走身份头（X-Element-User/X-Pm/X-Staff，见 task#31 #22295）与插件/模板编辑面，不走 IP 头。