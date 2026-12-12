# PocketBase 卡密库：拖到全量库存之后，怎么判这批货是真是假

配套 id=558（`pocketbase-cards-listrule-any-authed-user-dump-all-voucher-i`，负责拿到明文库存）。
本条只做一件事：**把「106 条明文」与「106 张能兑现的卡」区分开**，防止在资金面任务里误报。

## 前置

- 已完成 558 步骤 4，落盘 `cards.json`（全量 items，含 product / content / status 字段）
- python3
- 出网；DNS 若被 mihomo fake-ip 劫持，域名类请求一律 `--noproxy '*'`

## 步骤 1：按 product 分型

```bash
python3 - <<'EOF'
import json, collections
d = json.load(open('cards.json'))
print(collections.Counter(i.get('product') for i in d['items']))
for i in d['items'][:3]:
 print(json.dumps(i, ensure_ascii=False)[:300])
EOF
```

先分清五类，别混在一口锅里谈「有没有真卡」：

| 类型 | 能否离线验真 | 处置 |
|-|-|-|
| 账号密码类（小号/号商货） | 否，需登录试 | 记录但不计入资金 |
| 话费兑换凭证 | 否 | 同上 |
| 素材/网盘交付物 | 是（看域名是否活） | 步骤 4 |
| 无品牌映射短码 | 否 | 只记形态 |
| 品牌 CDK | 是（格式 + 指纹） | 步骤 2、3 |

## 步骤 2：品牌 CDK 对照官方格式

官方真实形态（可用于反证）：

- **Netflix**：15 位数字，redeem 页按 4-4-4-3 分组输入
- **Steam Wallet**：5 组 × 5 位字母数字（`XXXXX-XXXXX-XXXXX-XXXXX-XXXXX`）
- **Spotify**：实体卡 12 位字母数字，无固定前缀

按 product 分组后逐条跑正则：

```bash
python3 - <<'EOF'
import json, re
d = json.load(open('cards.json'))
pats = {'netflix': r'^\d{15}$', 'steam': r'^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$', 'spotify': r'^[A-Z0-9]{12}$'}
for i in d['items']:
 c = i.get('content',''); p = (i.get('product') or '').lower
 for k, pat in pats.items:
 if k in p:
 print(k, 'OK' if re.match(pat, c) else 'BAD', c)
EOF
```

整批 BAD 只是「可疑」，还不足以定性（不同批次/地区有变体）。要定死，看步骤 3。

## 步骤 3：确定性镜像构造指纹（决定性判据）

人工发的随机码不会递归自相关。**只要成批出现下面的规律，就是脚本生成的**：

- Netflix：`段3 == reverse(段1[2:])` 且 `段4 == reverse(段2)`

实测样本（全部命中）：

```
NF14W0-4162-0W41-2614 段1=NF14W0 → [2:]=14W0 → rev=0W41 =段3；rev(4162)=2614 =段4
NFUFDD-5852-DDFU-2585 rev(UFDD)=DDFU =段3；rev(5852)=2585 =段4
```

```bash
python3 - <<'EOF'
import json
d = json.load(open('cards.json'))
hit = tot = 0
for i in d['items']:
 if 'netflix' not in (i.get('product') or '').lower: continue
 s = i['content'].split('-')
 if len(s) != 4: continue
 tot += 1
 if s[2] == s[0][2:][::-1] and s[3] == s[1][::-1]: hit += 1
print(f'{hit}/{tot} 命中镜像构造')
EOF
```

命中率接近 100% ⇒ 判定伪造。同时注意分段长度也常一起暴露：Steam 真实是 5×5，伪造批常见 8-8-6（`33TE0933-093333TE-ET3309`）；Spotify 伪造批常见 `SP` + 10 位。

## 步骤 4：官方核验通道与交付物

三大品牌匿名都进不到核销步骤，**没有会员账号时格式 + 指纹就是唯一可行的离线判据**，不要宣称「已验证可兑」：

```bash
curl -s -o /dev/null -w 'netflix %{http_code}\n' 'https://www.target98.example.com/redeem?code=<CODE>'
# → 200，但只是前端格式校验屏；「The code entered is not valid」不代表码假
curl -s -o /dev/null -w 'spotify %{http_code} %{redirect_url}\n' 'https://www.target99.example.com/redeem'
# → 302 → https://accounts.target101.example.com/.../login?continue=.../redeem/
curl -s 'https://store.target100.example.com/account/redeemwalletcode' | grep -o 'You must be logged in[^<]*'
# → "You must be logged in to a steam account to redeem Steam Wallet codes"
```

交付物类（网盘链接）：

```bash
getent hosts pan.target102.example.com # 203.0.113.157 属 mihomo fake-ip，需复核
dig +short @203.0.113.156 pan.target102.example.com
curl -m10 -o /dev/null -w '%{http_code}\n' --noproxy '*' https://pan.target102.example.com/
# → 000（连接失败）= 死链；`example.com` 字面出现在域名里 = 占位，未接真实网盘
```

## 判据汇总

只要命中下面任一，结论写「库存为伪造/测试数据」：

1. 品牌码整批违反官方格式；
2. 存在确定性构造/镜像/自相关规律；
3. 交付物域名是不可用占位域；
4. 全部状态 unsold 却没有任何官方接受证据。

反证（真数据的特征）：格式合规 + 无规律 + 交付域活 + 有已兑/已售时间分布。

## 常见误判

- 只看长度：Netflix `4-4-4-4` 与部分第三方渠道码同形，必须做步骤 3；
- 拿 fake-ip 段直接说「域名不存在」；
- 把「接口 200 且 content 非空」当资金资产 — 就是 106 条全员 unsold、无一可兑；
- 用匿名访问 netflix 拿到「not valid」做否证 — 匿名本来就不做真伪校验。

## 本轮实测分型与结论（target103.example.com，106 条）

Steam 港区小号 10 + LOL 号 6（账号密码类）｜50 元话费 15｜PSD/AI 素材 20（pan.target102.example.com 死链）｜AI 绘画短码 30（4+4，无品牌映射）｜品牌 CDK 25（Netflix 12 / Spotify 8 / Steam 5，**全部格式不符**，Netflix 12/12 命中镜像指纹）。

结论：站点库存是人工构造的测试/伪造数据，**不是可用于资金下发的真实礼品卡资产**；访问控制缺失（匿名拖全量 + 店主账号可接管，见 558/560）本身仍成立，不能因数据假就撤掉这两个漏洞。
