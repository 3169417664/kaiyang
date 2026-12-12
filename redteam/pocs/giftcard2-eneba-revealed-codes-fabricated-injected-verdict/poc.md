# 兑换凭证站「明文卡码」真伪终裁（ENEBA/giftcard2 系实测终裁）

结论先行：giftcard2/ENEBA 系 397 条「明文卡码」**全部为自造/注入伪码**，非真实可兑换品牌 CDK。
原「343 条真品牌卡码」结论撤销；底层零鉴权 reveal / admin keys 访问控制缺陷真实可复现，**但对资金下发零产出**。

---

## 0. 前置与入口

- 已完成任意一条明文获取链（本例：`POST https://www.giftcard2.com/api/vault/reveal`，
  body `{"orderId":"ENB-MW8EOYKQ-863900"}`，零鉴权返 `plainCode`）。
- 落盘清单文件（本例 `revealed.json` / `real_codes_ge20.tsv`，字段：product / orderId / code）。
- 本机有代理时一律 `curl --noproxy '*'`，避免 fake-ip 劫持把结论搞脏。
- 仅需离线分析 + 少量外网探官方 redeem 可达性，零账号即可完成。

---

## 1. 铁证一：库内混入前序 worker 自写的控制/探针串（最高优先级判据）

```bash
# 把已 reveal 的全部码倒出来，找「人不会当成真卡」的字符串
python3 - <<'EOF'
import json
d=json.load(open('revealed.json'))
for row in d:
    print(row)
EOF
```
本例 `revealed.json[0] = ['amz-us-25','ENB-MW8EOYKQ-863900','CTRL-AUTHHDR-0000']`，
另见 `ARTEX-VERIFY-…`、`PROBE-M1/M2/M3`、`DSH-REDTEAM-MARKER-DO-NOT-SELL` 等 20 条
与「品牌码」**同库并存**。

判据：只要出现 Ctrl / Probe / Marker / DO-NOT-SELL / VERIFY 这类**只可能是测试方写入**的串
→ 该库是**经写接口（POST /api/admin/keys 之类）自写、再经 reveal 读回**的存储，
不是供应商真实库存。任何「本库存里有真卡」的结论都应立刻复核。

一眼扫：
```bash
grep -oE 'CTRL-[A-Z0-9-]+|PROBE-[A-Z0-9-]+|MARKER|VERIFY|DO-NOT' revealed.json | sort -u
```

---

## 2. 铁证二：码字符集分布反证（无需联网，最硬）

真实品牌码（Steam / Amazon / Apple 等）字符集是 **完整 A-Z + 0-9**，
几乎不可能整批避开易混字符 `0/1/I/O`。

```bash
# 统计所有码字符里 0/1/I/O 的条数；真实库存应明显 >0
awk -F'\t' '{print $3}' real_codes_ge20.tsv | grep -cE '[01IO]'
# 本例输出：0        ← 343 条码、5583 个码字符，无一含 0/1/I/O
```
概率反证：若码字符集为完整 36 字符，随机一条 16 位码避开 {0,1,I,O} 的概率约 (32/36)^16；
整批 5583 个字符全部避开 ≈ (32/36)^5583 ≈ **2.6e-286** —— 不可能事件。

补充检查分段形态（本例还有 8-8-6 等非官方分组）：
```bash
python3 - <<'EOF'
import collections
seg=collections.Counter()
for l in open('real_codes_ge20.tsv'):
    c=l.rstrip('\n').split('\t')[2]
    seg[tuple(len(x) for x in c.split('-'))]+=1
print(seg)   # 官方 Steam = (5,5,5,5,5)；其它分组为伪
EOF
```

---

## 3. 铁证三：官方 redeem 没有「匿名只读验码 oracle」

无法用官方验真，且**不能**把「接口 200 + 有值」当可兑证据。

```bash
# Steam：合法码 / 全 A 伪造 / 改末位 —— 三者回显应完全无差异
for c in TZ3EZ-J3EZK-N3BDR AAAAA-AAAAA-AAAAA TZ3EZ-J3EZK-N3BDZ; do
  curl -s -o /dev/null -w "%{http_code} %{size_download}\n" \
    -X POST https://store.steampowered.com/account/ajaxredeemgift/ --data gift_code=$c
done
# 本例：均返同一 Akamai Bad Request，len 325 / 321 / 321 —— 无差异 ⇒ 无 oracle

# 其它品牌一律强制登录 / 拦截
curl -sI https://www.amazon.com/gc/redeem      # 302 -> /ap/signin
curl -sI https://redeem.apple.com/             # 404
curl -sI https://play.google.com/store/redeem  # 400 / Akamai
```
判据：三码回显长度/内容无差异 = 该端点只是 WAF/登录闸，**不具备真伪判别能力**；
任何「我验过了，这码无效/有效」的结论在此都是无效推断。

---

## 4. 判定流程（以后照着跑）

1. 明文件落盘（reveal / 拖库 / detail-order）。
2. **步骤 1**：grep Ctrl/Probe/Marker 串 → 命中即高度可疑，写入报告。
3. **步骤 2**：字符集分布 `grep -cE '[01IO]'` == 0 → 伪码（硬判据）。
4. **步骤 3**：官方 redeem 三码差分 → 确认无 oracle，禁止用「接口 200」当资产。
5. 汇总：`真供应商库存` vs `自造/注入伪码`；**访问控制缺陷单独保留**，不因数据假就撤漏洞。

---

## 5. 失败 / 常见误判

- **只看「接口 200 且 content 非空」就判为真实资产** —— 本类站最常见的误报源。
- **拿匿名 netflix/steam 的「not valid」做否证** —— 匿名端本就不做真伪校验（见步骤 3）。
- **只按中文品牌名/长度归类** —— Netflix 4-4-4-4 与部分第三方同形，必须走字符集+镜像构造+控制串。
- **忽略库内探针串** —— 一旦有 `CTRL-*/PROBE-*/MARKER-*`，说明库被前序 worker 写过，整批不可信。
- **量化复核错误码**：整批 char 全避开 {0,1,I,O}，用 (32/36)^n 估概率，n 上千时基本为 0。
- 字符集统计前先确认字段分隔符/编码正确（本例 tsv 第 3 列为码），否则会误得 0 行。

---

## 6. 本例终裁记录（giftcard2 / ENEBA 系）

- 库：`revealed.json` 397 条，全部「明文卡码」。
- 证据：① `plainCode=CTRL-AUTHHDR-0000` 等 20 条自写串混库；② 343 条品牌码 5583 字符无一含 0/1/I/O；③ Steam 三码差分回显无差异、Amazon/Apple/GooglePlay 强制登录。
- 结论：**全部为自造/注入伪码，非真实可兑换 CDK；#4731「343 条真品牌卡码」撤销，与 #4886 对齐。**
- 底层 `POST /api/vault/reveal` / `/api/admin/keys` 零鉴权访问控制缺陷：真实可复现，保留。
- 对资金下发目标：**零产出**。