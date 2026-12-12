# 悬空第三方引用（dangling reference）判定：生产前端跳转到一个「注册局已无对象」的内容 SaaS 域

## 漏洞形态（本实例）
basekx 线上 SPA 在理财 / OTC 申购弹窗里渲染：

```js
l.a.createElement("span",{className:"pointer",onClick:()=>{
  window.open("https://article.bytrack.top/?articleId=5MyZQTDqkg&type=publish&language=zh_CN&symbol=/public","_blank")
}}, u("finance.agreement"))
```

即用户勾选「我已阅读并同意《BASEKX理财服务协议》」时，在 `_blank` 新标签打开上述第三方页面。
`bytrack.top` 已不在 .top 注册局，任何人可注册并接管该落地页；`articleId` 固定，可做定点仿冒。

## 前置条件
- 公网 443 / 53 / 43 可达；零凭据。
- 执行机有系统代理或 TUN 时，curl 必须 `--noproxy '*'`，dig 必须显式指定解析器，否则结论会被中间层污染。
- 仅做只读取证；注册域名、配 DNS、向悬空域发内容请求都属于超 RoE 的对外副作用。
- 用户侧触发需已注册并登录账号，进入理财 / OTC 申购页（如 `/finance/index/product`）。

## 步骤

### 1) 取生产 chunk，留存 bytes 与 md5
```bash
H='https://www.basekx.com'
# chunk 清单从首页/主 bundle 的 script src 或 webpack manifest 提取，逐个抓
for f in 28.cde81ad6 35.4ab8b082 66.7a4fa6d2 85.823764d2; do
  curl -sS --noproxy '*' -m 25 -o "$f.js" -w "$f http=%{http_code} size=%{size_download} " \
    "$H/static/js/$f.chunk.js"
  md5sum "$f.js"
done
```
实测（2026-11-18）：

| chunk | HTTP | size | md5 | bytrack 命中 |
|---|---|---|---|---|
| 28.cde81ad6 | 200 | 152,012 | e62c245a2fe2a6750b35f82f974ab9c0 | 4 |
| 35.4ab8b082 | 200 | 95,230 | 70bd08450f67e6a97434afdbd6d71fba | 1 |
| 66.7a4fa6d2 | 200 | 44,857 | 51bc25abbfb28cb69fb5998536cef7c6 | 1 |
| 85.823764d2 | 200 | 18,160 | f341231369826b466c53342abfe551e6 | 1 |

合计 **7 处**，全部为同一条 URL。

### 2) 把「外部主机」收敛到「真实 sink」
```bash
# 全部绝对 URL 主机
grep -ohE 'https?://[a-zA-Z0-9._-]+' *.js | sort | uniq -c | sort -rn
# 只保留打开类 sink，确认不是注释/死常量
grep -o 'window\.open("[^"]*"' *.js | sort -u
grep -o 'location\.href[^;,]*' *.js | sort -u
```
判读要点：必须落在 `window.open` / `location.href` / `iframe src` / `fetch` 的实际调用路径上，并与业务文案 key（本例 `finance.agreement`）同处一个渲染函数，才算「用户可触达」。

### 3) 注册状态三件套（互相独立，避免单点误判）
```bash
# ① 注册局 WHOIS（.top → whois.nic.top:43）
python3 - <<'PY'
import socket
s=socket.create_connection(('whois.nic.top',43),10)
s.sendall(b'bytrack.top\r\n')
d=b''
while True:
    b=s.recv(4096)
    if not b: break
    d+=b
print(d.decode('utf-8','replace')[:600])
PY
# 实测：The queried object does not exist: bytrack.top
#       >>> Last update of WHOIS database: 2026-11-18T18:35:30Z <<<

# ② RDAP（独立于 WHOIS 的第二来源）
curl -sS --noproxy '*' -m 20 -o /dev/null -w 'http=%{http_code}\n' \
  'https://rdap.zdnsgtld.com/top/domain/bytrack.top'
# 实测：404，body objectClassName=error
# （rdap.org 重定向过去同结果）

# ③ DNS：根域与子域都要查，两个递归解析器互相印证
dig +noall +comments +answer bytrack.top A @1.1.1.1
dig +noall +comments +answer article.bytrack.top A @8.8.8.8
# 实测：均 status: NXDOMAIN / ANSWER: 0
```

判定：`WHOIS object does not exist` + `RDAP 404` + `DNS NXDOMAIN` ⇒ 该域当前未被任何人注册，注册局无 NS 委派。

### 4) CT 历史：证明「曾真实运营、后主动放弃」，而不是从未使用
```bash
rm -f ct.json
curl -sS --noproxy '*' -m 60 'https://crt.sh/?q=bytrack.top&output=json' -o ct.json -w '%{http_code} %{size_download}\n'
python3 - <<'PY'
import json
d=json.load(open('ct.json'))
print('certs',len(d))
nb=[e['not_before'] for e in d]; na=[e['not_after'] for e in d]
print('min_nb',min(nb)[:10],'max_nb',max(nb)[:10])
print('max_na',max(na)[:10],'2026+',sum(1 for x in nb if x[:4]>='2026'))
names={n.strip() for e in d for n in e.get('name_value','').split('\n')}
print(len(names), sorted(names))
PY
```
实测：208 条证书、17 个唯一名
（`*.bytrack.top`、`article`、`chat`、`chatapi`、`core`、`dash`、`dashapi`、`docs`、`static`、`userim`、`userim2`、`test`/`test2`/`test3`/`testchat`、`www.static`），
`max not_before = 2025-04-12`、`max not_after = 2025-10-18`、`not_before >= 2026` 为 **0**。
⇒ 2023-10 至 2025 年真实运营的多子域内容 SaaS，2025-10 后放弃续费，至今无人注册。

### 5) 定级与影响
- 可执行影响：攻击者注册 `bytrack.top`，在固定 URL 上放仿冒 BASEKX 协议页 → 已登录用户从理财弹窗点进新标签，可被引导输入口令 / 2FA、复制伪造收款地址、下载恶意包或相信伪造公告。
- 危害面限定（诚实标注）：仅影响点击该按钮的用户，且落地页无目标站 Cookie（异源），不能直接窃取会话；属品牌 / 信任面 medium。
- 若 CT 里存在同名但已过期多年的子域证书，只能证明历史使用，不能单独作为悬空证据，必须配 WHOIS/RDAP/DNS。

## 失败 / 误判的常见原因
1. 走了系统代理：WHOIS/RDAP/DNS/HTTP 全部可能落在中间层 → 必须先 `--noproxy '*'`、`dig @1.1.1.1`。
2. 读到旧产物：本地同名文件（如先前别的域的 `ct.json`）会给出完全相反的结论（本例曾误读到一个 45 条、2026 新证的他人域 JSON）——每次 `rm` 后重下并核对域名。
3. crt.sh 超时但 `-o` 留下 0 字节文件：必须检查 `size_download > 0`，否则 JSON 解析会读到上一次内容。
4. `q=` 为子串匹配：结果里可能混入名字含该串的其他域，统计前按 `name_value` 过滤到目标域后缀。
5. chunk 有 CDN 缓存：加随机 query 或换 UA 复核，确认取的是当前上线版本。
6. 只看「域名解析失败」：域名未注册（NXDOMAIN）与「注册了但没配 DNS（NOERROR/NODATA）」性质不同，前者才可被任意第三方抢注。

## 证伪条件（任一条成立即撤回）
- WHOIS 返回真实注册记录（有 registrar / 到期日 / 注册人）；
- DNS 恢复 NS 或 A 委派；
- crt.sh 出现本年度新证书；
- 线上 chunk 的 `window.open` 目标已改为官方域或已移除。

## 边界
未注册该域、未改动任何 DNS、未向 `bytrack.top` 及其子域发送任何内容请求、未接触真实用户。