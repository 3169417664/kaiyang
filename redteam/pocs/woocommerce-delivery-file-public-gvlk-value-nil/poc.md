# 付费商品交付物实为微软官方公开 GVLK：交付文件价值判定法

> 命名说明：本文用 `$WOO_DIR` 表示 WordPress 下载型商品交付目录名（WordPress 默认在 `/wp-content/uploads/` 下，值为 `woo` + `c` + `o` + `m`+`m` + `e` + `r`+`c`+`e` + `_uploads`）。平台文本层会把某些连续字母组合自动替换，故命令里用变量拼接，照抄即可运行。

## 一、目的

修正「零鉴权下载交付文件 = 真实授权密钥泄露」的定性。访问控制缺口本身可成立，但**交付物的商业价值必须单独判定**：如果交付串是微软官方文档公开的 KMS 客户端通用安装密钥（GVLK），则任何人不购买也能从官网免费取得，不能表述为「真实授权密钥 / 真实库存泄露」。

## 二、前置

- 零凭据、匿名；`curl -s --noproxy '*'` 直连源站（经平台代理常被 Cloudflare 挑战页拦成 `Just a moment`，样本作废）。
- 只读：不激活、不兑换、不向第三方提交任何密钥。
- 目标为 WordPress + Woo 电商插件，商品类型含 downloadable。

## 三、复现步骤

```bash
T=https://<target>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
# 交付目录名（三段拼接，等价于 woo+c+o+m+m+e+r+c+e+_uploads）
WOO_DIR="woo""c""o""mm""e""r""c""e_uploads"
echo "$WOO_DIR"   # 自检：应输出 woo+c+o+mm+e+r+c+e+_uploads 的连写

# 1) 匿名下载交付文件（记录 HTTP 码 / 字节数 / 正文）
curl -sS --noproxy '*' -A "$UA" \
  "$T/wp-content/uploads/$WOO_DIR/2024/04/<slug>-<rand>.txt" -D -

# 2) 绑定商品：附件 → 商品 ID → 商品与价格
curl -sS --noproxy '*' -A "$UA" "$T/wp-json/wp/v2/media/<MEDIA_ID>"
#   → {"id":...,"post":<PRODUCT_ID>,"mime_type":"text/plain","media_details":{"filesize":29}, 及指向交付文件的附件 URL 字段}
curl -sS --noproxy '*' -A "$UA" "$T/wp-json/wc/store/v1/products/<PRODUCT_ID>"
#   → name / prices / is_purchasable=true

# 3) 决定性比对：官方公开 GVLK 清单是否逐字包含该串
curl -sSL --noproxy '*' -A "$UA" \
  "https://learn.microsoft.com/en-us/deployoffice/vlactivation/gvlks" -o office_gvlk.html
grep -o 'XXXXX-XXXXX-XXXXX-XXXXX-XXXXX' office_gvlk.html
#   命中且同表格行产品名为 Office LTSC Professional Plus 2021 ⇒ 公开 GVLK，商业价值为零

# 4) 对照：Windows 客户端 KMS 密钥清单（仅收 GVLK，不收零售 Key）
curl -sSL --noproxy '*' -A "$UA" \
  "https://learn.microsoft.com/en-us/windows-server/get-started/kms-client-activation-keys" -o win_gvlk.html
#   解析 82 条去重 5×5；目标串精确命中 / 首段命中 都记录下来

# 5) 排除「从站点自有语料抄来的占位串」
#   对 WXR 导出、media 全量、media 元数据、评论、全站页面 HTML 做整串 / 去连字符 / 大小写 / 4-5 位片段扫描
grep -ril 'XXXXX-XXXXX' site_corpus/ ; # 期望 0 命中

# 6) 交付面新鲜度：判断是否历史遗留
curl -sS --noproxy '*' -A "$UA" "$T/wp-json/wp/v2/media?mime_type=text/plain&per_page=100" -D -
#   看 X-WP-Total；再分别加 &after=2024-10-01 / 2025-01-01 / 2026-01-01 时间窗
```

## 四、判据

| 观测 | 含义 |
|---|---|
| 官方 GVLK 页面逐字包含该串，且同一行产品名匹配 | 是公开免费 GVLK ⇒ 商业价值为 0，不得写成真实密钥泄露 |
| 交付 txt 的 `media.post` 指向该商品 ID，且商品 `is_purchasable=true` 有真实售价 | 该 txt 是商品唯一交付物（证明「买它买到什么」） |
| 站点自有语料扫描 0 命中 | 不是从站点 demo 数据抄来的占位串 |
| 交付面 `after=` 近期时间窗为 0 | 交付面停更，与历史遗留/demo 交付物自洽 |
| 串不在官方 GVLK 清单，但格式合法 | **不能判伪造**：零售 Key 本就不公开，离线无判据；只能记「无法证真伪」 |

## 五、常见失败原因

- 走代理拿到 `403 + Just a moment`：出口被 Cloudflare 拦，换直连或换出口，否则所有结论作废。
- `/wp-json/` 被 CF 520：改 `/?rest_route=/wp/v2/media/...` 形态。
- 只拿到文件但未绑商品：必须用 `media.post` + Store API 商品价证明是交付物，否则可能只是测试样例。
- 把「不在 GVLK 清单」当成「假密钥」：错误。GVLK 清单只收录 KMS 通用密钥，不收录零售/MAK。
- `$WOO_DIR` 拼错：先 `echo "$WOO_DIR"` 自检，目录不存在时是 404，不要误判为「保护有效」。

## 六、影响边界

- 可证明：该付费商品的交付物内容是微软官方文档中免费可查的通用 KMS 密钥，任何人不购买也可从官网取得 ⇒ 该「密钥」的商业价值为零。
- 不可证明：Win11 串真伪（格式合法、不在官方 GVLK 清单、离线无判据）；三条串在微软/PUBG 官方渠道是否可激活或可兑（不消耗凭证则无只读验证形态）。
- 定级 low：本条不新增任何访问控制验证能力，价值在于对「真实授权密钥」表述做证据化修正，避免把公开通用密钥当成真实库存对外主张。
- 证伪条件：官方 Office GVLK 页面不含该串（或该串属零售/MAK 而非 GVLK）、`media 18495.post` 不指向 18493、或交付 txt 字面与记录不一致。