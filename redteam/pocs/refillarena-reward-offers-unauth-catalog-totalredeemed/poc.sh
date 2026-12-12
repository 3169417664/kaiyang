# 前置
- 目标为 Next.js + NextAuth + MongoDB 的自研礼品卡/积分商城，存在会员积分体系（/api/user/points）。
- 无需任何账号 / Cookie / Authorization。
- 直连：本机或平台有 mitm 代理时必须 `--noproxy '*'`（或 requests `Session.trust_env=False`），否则 TLS 断连/响应被改写 = 本类目标最常见假阴性。

# 1) 主判据：零鉴权取全量兑换 offer
curl -sS --noproxy '*' https://<TARGET>/api/reward-offers -o offers.json -w 'HTTP=%{http_code} SIZE=%{size_download}\n'
# 期望：HTTP 200，JSON 数组，条数 = 在架 offer 数（本实例 10 条 / 6944B）

python3 - <<'PY'
import json
j = json.load(open('offers.json'))
print('offers=', len(j))
print('keys=', ','.join(j[0].keys()))
for x in j[:3]:
    print(x['_id'], x.get('brandName'), 'pointsCost=', x.get('pointsCost'),
          x.get('discountType'), x.get('discountValue'), 'totalRedeemed=', x.get('totalRedeemed'))
PY

判据（三条同时成立才算命中）：
1) 200 + JSON 数组且条数 > 0，每条是完整文档而非骨架/占位；
2) 字段集含 _id / brandName / pointsCost / discountType / discountValue / maxDiscount / minPurchaseAmount / validityDays / isActive / totalAvailable / totalRedeemed / createdAt / updatedAt（本实例 24 字段）；
3) totalRedeemed 为真实非零、各条不同的成交量（不是 0 占位），且该数据在 /api/settings、/api/brands 等已公开面中不存在。

# 2) 写面存在性对照（证明不是静态兜底）
curl -sS -o /dev/null -w '%{http_code} %{size_download}\n' --noproxy '*' https://<TARGET>/api/rewards/redeem
# 期望 405/0（路由真实存在、GET 不允许）
# 前端 chunk（/_next/static/chunks/app/[lang]/account/page-*.js）可还原写面契约：
#   fetch("/api/rewards/redeem", {method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify({offerId: C._id})})
#   分支：401 → "Please login first"；400 → error 含 "Insufficient points" / "reward_unavailable" / "invalid_offer"
# 说明：写面按会话扣 pointsCost，积分 0 时 400，未见零成本调用 → 本条只主张读面无鉴权。

# 3) 影响判定
泄露：全部在架 offer 的 _id（可直接作为写面 offerId 输入）、pointsCost、折扣类型与面值、maxDiscount、minPurchaseAmount、validityDays、isActive，以及**真实兑换成交量 totalRedeemed**（属运营数据：哪档商品被兑了多少，站内其它公开面不提供）。
不构成访问控制验证：仅读，不含用户积分、不含券码、不含他人账户。
定 low 的理由：单条记录本身是「商品-积分」对应关系（营销侧多半会公开），真正新增的是 totalRedeemed 运营量与 offerId 全集；价值在于给后续「兑换扣分原子性 / 折扣券与 store-credit 叠加」验证提供零成本取材面。

# 失败常见原因
- 走了代理 → TLS EOF / 响应被改写；先 `--noproxy '*'` 直连并做一次对照。
- 路径因构建不同 → 从积分/商品页 chunk 里 `grep -oE '/api/reward[a-z/-]*'` 定位（也可能是 /api/rewards/offers）。
- 返回 `[]` → 当前无在架 offer，不等于无鉴权；用写面 405 或 /api/brands 做正控。
- 只拿到商品页已公开的折扣文案 → 必须核对 totalRedeemed 与 _id 是否在同响应中出现，否则不能主张运营数据泄露。

# 证伪条件（本实例均已实测排除）
1) 该端点需要会话 → 零 Cookie 直接 200/6944B，排除；
2) 返回体为空或仅骨架 → 10 条完整文档含 totalRedeemed 计数，排除；
3) 该数据在其它公开面已存在 → /api/settings（17 键）无 reward offer 数据、/api/brands 为礼品卡目录，均不含 pointsCost/totalRedeemed，排除。

# 查重说明
RefillArena 已有 /api/settings 整集合泄露（kb#833）、/api/rewards/tasks/submit 并发（kb#923）等条目，均不涉及 /api/reward-offers 读面，本条为新增利用点，不重复。