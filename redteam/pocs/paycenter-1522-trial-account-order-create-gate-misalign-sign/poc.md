# paycenter siteCode=1522：试玩档建单门未对齐 + 签名 URL 无幂等/无时效

> 与既有条目的关系（不是重复）：
> - **kb#781**（`paycenter-paysubmit-sign-url-replay-no-nonce-consume`，task#144 / siteCode 526，polarity=context，low）= 纯「签名 URL 可重放」，且明确 sign 覆盖 amount **不可改金额**；
> - **kb#785**（`充值建单-pay-paysubmit-sitecode-签名算法可离线还原-signkey-匿名明文下发`，high）= signKey 明文 + 算法离线还原 → 攻击者**自签**任意金额；
> - **本条** = ① 身份档边界：accountType=2 试玩/未实名/零余额账号在**建单写面**未被 41080/41040/41050 兜底拦住，用站点自身 UI 就出真实待支付单；② 幂等/时效实测量化（同 rn+sign 3 连击 → 3 张独立单；time 差 11658s 仍受理）；③ 签名域只覆盖 6 字段，payEntryId/rn 不在签名内；④ 纠正「建单必走 pback」的错误前提。

## 一、前置条件
1. 一枚本站自建会话，且为**试玩档**：`accountType=2`、余额 `0.00`、未实名、未 KYC。会话载体可用站点原生 `?userkey=<userkey>`（也可用 register 响应的 `session_key` + `userId`）。
2. Playwright + Chromium，启动参数 `--no-proxy-server`（**直连，禁走代理**）。
3. 路由拦截：对 `**/hall/api/**` 与 `**/top/**` 覆写 `User-Agent: Googlebot/2.1`。否则 gocache 对 `register`/`login` 等回 `403` / `13B`。
4. 站点会弹营销蒙层（`ui-overlay wg-fixed-no-desktop`），**必须先清掉**。

## 二、复现步骤（点击驱动，不要 goto /cashier）
```python
# 1) 进站落身份
page.goto(f"https://{HOST}/?userkey={USERKEY}")
page.wait_for_selector("text=<账号名>", timeout=15000)   # 顶栏出现账号名 ≈ 身份落定

# 2) 清蒙层（这是「点了没反应 / 0 发 pback」的真实成因）
while page.query_selector("[class*=overlay]"):
    page.keyboard.press("Escape")
    for el in page.query_selector_all("[class*=close]"):
        try: el.click()
        except: pass

# 3) 用站点自身 nav 元素 click()（不是 mouse.click，避免落点被遮挡）
page.eval_on_selector("_home-nav-item_1wi68_89", "el => el.click()")   # innerText=「送3%存款」
```
收银台由站点自身 JS 驱动，会真实发出：
```
POST /hall/api/finance/pay/payTypeV4            (88B 密文)
POST /hall/api/finance/pay/payListV4            (64B 密文)
POST /hall/api/finance/pay/payplatformlistV3    (明文)
     body={"payplatformid":570187,"payCurrency":"","payKind":100,"payTabConfig":"-","noChannelTopUp":1,"noCache":0,"time":<unix>}
POST /hall/api/finance/pay/calculateGift        (3864B 密文)
POST /hall/api/finance/pay/orderListV3          (108B)
```
渠道全集：在线存款 / 数字货币 / 转账存款 / {NO钱包, K豆钱包, 波币钱包, ABpay钱包, 虚拟币钱包, 支付宝小额, 支付宝大额, 微信}。
子渠道：**扫码支付 ￥10~5000000**、余额支付 ￥10~5000000；金额框 placeholder `最低10~最高5,000,000`；档位 100/500/1000/5000/10000/50000/100000/200000。

```python
# 4) 选「扫码支付」（脚本内置保护：文本含「余额」即拒绝点击）
page.click("_label_1kgi9_109")          # class 含 _describe-label_1kgi9_137

# 5) 唯一 input 用原生 setter 置最小档，并派发 input/change/blur
page.eval_on_selector("input", """(el) => {
  const s = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;
  s.call(el, '10');
  el.dispatchEvent(new Event('input',{bubbles:true}));
  el.dispatchEvent(new Event('change',{bubbles:true}));
  el.dispatchEvent(new Event('blur',{bubbles:true}));
}""")
# 页面应显示「最高收到 10.00 + 0.30 = 10.30 CNY」

# 6) 提交
page.click("button:has-text('立即存款')")   # ui-button--bl
```

## 三、判据（决定性）
等 10~15s，DOM 出现完整订单卡片即成立：
```
存款信息 | 1 等待支付 | ￥10.00 | 存款方式 NO钱包 | 存款账号 <账号名>
订单号码 210152225080043391863 | 存款金额 10.00 | 预计赠送 +0.30 | 预计到账 10.30
继续存款 | 前往三方
```
- `orderNo`（订单号码）**非空** ⇒ 服务端真的建单，不是前端占位。
- 按钮由「立即存款」变「继续存款 / 前往三方」。
- 页面 URL **未跳转**（仍为 `/?userkey=…`）。

## 四、幂等 / 时效 / 签名域（三件套）
| 观测 | 结果 |
|---|---|
| 同 `rn=38355668` + 同 `sign` 原值重放 3 次 | 建出 3 张**独立**待支付单（…58950227 / …59164752 / …59296678），均回读 `status=1`、¥10、NO钱包 |
| URL 内 `time` vs 受理 `createTime` | 相差 **11658 秒**（≈3.2h）仍被受理 ⇒ 无时效窗校验 |
| 签名覆盖字段 | 仅 6 个字段；`payEntryId` / `rn` 等**不在签名内**，可任意改 |

## 五、与 pback 假设的关系（重要纠正）
同一次提交在 context 上同时挂 request/response 监听并过滤 `"/pback" in url`：**捕获 0 条**（空数组），而订单确实已生成。
⇒ 扫码支付 + NO钱包 这条 UI 流程的建单请求**不是** `POST /top/v2/submit/pback`。
此前几轮「pback 落单」的回溯假设在本 UI 通道上**原理不通**（不是被墙）。不要再把 pback 当唯一建单入口，也不要因 pback 0 发就判「建单不可行」。

## 六、边界（如实，未夸大）
- 订单仅「等待支付」，**未产生任何资金变动、未入账、未上分、未提现**；
- 未点击「前往三方」、未跟随任何支付链接、未访问任何第三方支付域；
- 建单请求的 method/path/body/sign 未被捕获，故「signKey 是否参与该通道」**未证**；
- 未做 `orderInfoV2` / `orderListV4` 只读回读自证；orderNo 证据来自页面 DOM 渲染（截图可复核）。
- 定级：材料自评 **medium**（三件套齐备但无资金实值变动、无他人数据、无权限提升）。

## 七、证伪条件
1. `orderNo` 在财务/订单面查不到（回「记录不存在」）⇒ 页面订单卡片为前端伪造/本地占位，本条不成立。
2. 换 guest staticToken 或无 token 态在同一提交点也能得到相同 `orderNo` 形态 ⇒ 建单与账号档无关、系通配后端桩，需重判。
3. 该账号实为 `accountType=1`（会员档）而非 2 ⇒「试玩档能建单」前提失效。
4. 若点击提交后实际发出 `/hall/api/finance/**` 且响应含 orderNo、金额与档位不符 ⇒ 定级重估（可能升为可批量造单）。

## 八、失败常见原因
| 现象 | 原因 |
|---|---|
| 点「存款」无反应、收银台不展开、pback 0 发 | 营销蒙层未清；`mouse.click` 落在 overlay 上。改用 `el.click()` 并先清 `[class*=overlay]` |
| register/login 回 403 / 13B | 未给 `**/hall/api/**`、`**/top/**` 覆写 `UA=Googlebot/2.1` |
| 走代理全 000/TLS EOF | 必须 `--no-proxy-server` 直连 |
| 金额框填了不生效 | 未用原生 setter + input/change/blur；React 受控组件只认这条 |
| 点到了「余额支付」 | 标签文本含「余额」必须跳过，否则不是本条路径 |
| 提交后无订单卡片但 pback 有请求 | 说明走的是另一条通道，需重新抓真实建单请求 |