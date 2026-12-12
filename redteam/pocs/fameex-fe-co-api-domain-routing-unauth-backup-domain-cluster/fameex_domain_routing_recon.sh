# fameex 系交易所网关：/fe-co-api/common/settings/domain-routing 零鉴权泄露备用域名族
# 归类 info-leak / 严重度 low / 零凭据只读

## 一、前置条件
- 无需账号、Cookie、token、签名、Referer。
- 目标须可达（fameex 侧为 Imperva 前置）；被限速时换出口 IP 重试，串行、间隔 ≥2s。
- 本机若跑 TUN / fake-IP / 全局代理，curl 必须加 --noproxy '*'，否则会拿到代理页造成假阳性。

## 二、请求（唯一必需的一发）
curl -sk --noproxy '*' \
  'https://webapi.fameex.com/fe-co-api/common/settings/domain-routing?domain_type=4' \
  -w '\n%{http_code} %{content_type}\n'

### 实测响应（2026-11-18 01:37 UTC，HTTP/2）
HTTP 200  application/json;charset=UTF-8

{
  "code": "0",
  "msg": "Success",
  "data": {
    "domain_list": [
      "1ayhgq0jpt.info",
      "9wh3dnuluh.info",
      "z1w37t.vip",
      "ghtss6.vip",
      "u9ah2ibsy.club",
      "cis9n3mgs.club",
      "d02iitzrm1.com",
      "kjfx7b9x7m.com"
    ],
    "suggest_interval": 1000,
    "<另一个 *_interval 字段>": 2000,
    "version": "1"
  },
  "succ": true
}

注：响应里第二个 interval 类字段名在下游存档时被文本替换污染，实际字段名以抓到的原始响应为准；
不影响判据——只要 domain_list 存在即成立。

## 三、交叉验证（说明不是单点配置错误、也不是兜底页）
1) 换父域，同后端同列表：
   GET https://speed.fameex.com/fe-co-api/common/settings/domain-routing?domain_type=4
   → HTTP/2 200，domain_list 与 webapi 完全一致。

2) domain_type 参数被后端忽略：
   0 / 1 / 2 / 3 / 4 / 5 / 6 全部返回同一列表。

3) 阴性对照（排除 SPA / 网关 catch-all）：
   GET https://speed.fameex.com/fe-co-api/common/settings/config
   → HTTP/2 404
   {"timestamp":"...","path":"/fe-co-api/common/settings/config","status":404,
    "error":"Not Found","message":null}
   GET /fe-co-api/common/settings → 同样 404。
   说明 200 确由该单一配置端点产生，而不是任何路径都回 200。

## 四、扩线用法：从 8 个域名到同运营方资产面
对 domain_list 逐个做 A / CNAME 解析（dig +short），实测聚类结果：

  www.<leaked-domain> → witsite2603.cdnhhh.net / witsite2604.cdnhhh.net
  www.<leaked-domain> → c7a1a72a.lalcsafeip.com.cname.omutn.com
  www.<leaked-domain> → 520a86ae.<leaked-domain>.cname.wzcqvu.com

即这批域名与主站备用域共用同一 byteshield / lalcsafeip WAF 家族，可判定为同一运营方的
影子域名族（shadow domain cluster）。后续可直接：
- 用这些域作为 Host/SNI 复测同一后端（绕过被封主域、规避单域限速）；
- 把它们加进子域爆破/证书反查的种子，扩到更多同族资产；
- 对比各域前置（Imperva / byteshield / lalcsafeip）差异，寻找防护更弱的一条作为横向入口。

## 五、判据（三态，必须带对照）
- 成立：200 + application/json + body 含 "domain_list":[...] 且非空。
- 假阳性：200 但 body 为 HTML/SPA 外壳或固定长度兜底页 —— 只能认 JSON 字段，不能认状态码。
- 不存在/前缀错：404 或 401（服务前缀是 /fe-co-api，不是 /fe-api、/api、/fe-co）。

## 六、常见失败原因
- Imperva 限速：403 / 空回包 / 挑战页 —— 换出口 IP，降频到 ≥2s 串行。
- 误走本地代理：未加 --noproxy '*'，拿到代理自有错误页。
- 用错 Host：只认业务父域（webapi/speed/www），裸 IP 或无关 Host 会被前置直接拒。
- 过度解读：本漏洞是基础设施信息泄露（low），本身不可直接接管；价值在于扩线与后续侦察，
  汇报时不要抬成中高危。