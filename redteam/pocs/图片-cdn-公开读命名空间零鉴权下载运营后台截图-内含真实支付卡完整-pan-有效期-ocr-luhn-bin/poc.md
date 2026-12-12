# 图片 CDN 公开读命名空间 → 运营后台截图泄露真实支付卡（PAN + 有效期）

## 结论 / 这条能干什么
代充、发卡、代购类站点常把运营侧截图（支付结算页、订单页、后台看板、操作教程图）直接丢进**对公网零鉴权可读**的图片 CDN 命名空间（Cloudflare 前置很常见）。对象名多为不可枚举随机串，但只要 URL 出现在页面、客服对话、搜索引擎或第三方缓存里，任何人零凭据即可长期下载；且 Cloudflare 边缘缓存（`cf-cache-status: HIT`）会让"下架源文件"无法即时止损。

本例从一张运营方结算页截图里 OCR 出**完整信用卡卡号 + 有效期 + 安全码**，属可直接用于无卡支付（CNP）的支付卡数据。

## 前置条件
- 零账号 / 零 Cookie / 零 Authorization，公网可达即可。
- `curl --noproxy '*'` 直连（走本机或平台 mitm 代理会改写/截断二进制，造成假阴性）。
- 浏览器 UA（Chrome/131 一类）。
- OCR：`rapidocr_onnxruntime` + Pillow + numpy（无 OCR 时先落盘用其他引擎/肉眼，但"判真"必须有文本）。
- 入口怎么找：站点页面 `img/src`、CSS `url()`、前端 JS 里的图片域常量；对象名常见形如 `<13 位毫秒时间戳>-image.png`、`image-<uuid>.png`、`<sha256[:32]>.png`。

## 步骤 1：取对象（主判据）
```bash
H='https://img.<主域>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sS --noproxy '*' -A "$UA" -D hdr.txt -o 01.png \
  -w '%{http_code} %{size_download} %{content_type}\n' \
  "$H/<对象名>.png"
```
判据（四条同时成立）：
1. HTTP 200；
2. `content-type: image/png`；
3. 落盘文件 PNG 魔数 `89504e47`，chunk 结构完整（IHDR + IDAT×N + IEND），IEND 后无多余字节；
4. 响应头带 `cf-cache-status: HIT`（说明是边缘直出的公开静态对象，与登录态无关）。

## 步骤 2：证明是"命名空间公开读"而非单文件异常
同宿主再取 20~30 个同族对象（页面引用到的 + 同命名规则的），全部 200 ⇒ 该命名空间匿名可读。**只测一个文件就下结论容易被当成孤例。**
```bash
for u in $(cat urls.txt); do
  curl -sS --noproxy '*' -A "$UA" -o /dev/null \
    -w "$u %{http_code} %{size_download} %{content_type}\n" "$u"
done
```

## 步骤 3：OCR 提取文本
```bash
python3 - <<'PY'
from rapidocr_onnxruntime import RapidOCR
from PIL import Image
import numpy as np
e = RapidOCR()
r, _ = e(np.array(Image.open('01.png').convert('RGB')))
print('\n'.join(x[1] for x in r))
PY
```
判据：文本里同时出现
- 「卡号」+ 16 位数字串（常带 4-4-4-4 空格分组）；
- 「有效期 (月/年)」+ `MM / YY`；
- 常见还会有「安全码 / CVV」与金额、账单地址。

**OCR 结果必须复核**：2x/3x 放大重复 OCR 2~3 次；对卡号行坐标做裁剪后 6x 放大再 OCR，确认不是低分辨率误识。**入库/交接时卡号一律打码保存**（保留前 6 位 BIN + 前/后各 2 位即可），原始证据只留在受控目录。

## 步骤 4：判真三项（缺一不可）
| # | 判据 | 做法 |
|---|---|---|
| a | **Luhn 校验 PASS** | `n='<16位>'; s=sum((int(c)*(2 if i%2 else 1)-9 if int(c)*(2 if i%2 else 1)>9 else int(c)*(2 if i%2 else 1)) for i,c in enumerate(reversed(n))); print(s%10==0)` |
| b | **BIN 属真实卡组织段** | 前 6 位查卡组织号段（如 532959 → Mastercard），不要停在"16 位数字"层面 |
| c | **图像非打码/非模糊** | 卡号区裁剪后算 Laplacian variance，>100 视为清晰；明显马赛克/涂抹直接判否 |

**阴性对照必做**：同批教程图里常见教学假卡 `1234 5678 9012 3456`，Luhn 必然 FAIL。用它能证明上面三项判别确实能区分真假卡号，而不是"所有 16 位数字都被当成泄露"。

## 步骤 5：定性（不要超卖/低卖）
- 泄露物 = **完整 PAN + 有效期（+ 可能 CVV）** ⇒ 可直接用于无卡支付（CNP）交易，按 high 交付。
- 仅"图片可公开下载"是低价值描述，必须把判真后的数据种类写清楚。
- 影响面写法：同宿主同批对象 200 的数量 + 对象命名跨度（如按月分布）估算，不要逐个下载全量。

## 失败 / 误判的常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 403 / `text/html` 挑战页 | Cloudflare 挑战或路径错：换直连、换 UA、核对对象名大小写与后缀 |
| 200 但 `content-type: text/html` | SPA 兜底或 WAF 拦截页：必须看 PNG 魔数，不能只看状态码 |
| 200 + image/png 但字节数很小（几百 B） | 占位图/1x1 图：看 IHDR 尺寸与 OCR 是否有业务文本 |
| `curl: (52)` / 000 / 文件截断 | 走了代理或被中间设备改写：加 `--noproxy '*'`，复核 sha256 与 IEND |
| OCR 出 16 位但 Luhn FAIL、且数字明显重复 | 教学假卡/占位图，不要报 |
| Luhn PASS 但属公开测试卡段（如 4111 1111 1111 1111） | 需结合截图上下文（真实结算页、金额、账单地址）与卡组织测试段清单联合判断；测试卡段单独标注，不按真实卡计 |
| 只有一张图 200，其它 404 | 可能确实单文件：降级为单对象泄露，别写"命名空间公开读" |

## 修复方向
- 对象存储桶置 private，只通过后端签名 URL / 后端代理下发；
- 运营侧截图（含结算页、发票、卡信息）禁止进入任何公开 CDN 命名空间；
- 事故处置需同时 purge Cloudflare 边缘缓存 + 删除源对象，单删源文件不生效。