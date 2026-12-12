# 16688 商城真实边缘 shopApi 零鉴权 + captcha/check 独立频控卡点

## 结论

1. `POST /shopApi/order/status` 在**真实业务边缘**（阿里云 ESA，43.109.133.202 / .133.204 / .215.52）零 Cookie 零账号零签名即可按 `trade_no` 返回订单存在性与支付状态：`92B` 命中带 `status`，`64B`「订单不存在」。
2. 同一路径打**旧源站** `110.42.5.89`（Host 同上）一律 `56B {"code":0,"msg":"系统未授权或已过期"}` —— 鲸软（供应商）的 Host 授权门**只在旧源站**，真实业务边缘完全不设防。
3. 边缘 WAF（`GET /` 回 200/12160B 挑战页，含 `window._waf_is_mobile`）**只护 HTML 面**，`/shopApi/*` 全部 JSON 直出。
4. `POST /shopApi/captcha/create` 零鉴权下发完整滑块素材（背景+拼图 PNG base64、`challengeId`、`pieceTop` 每次随机 9/12/38/44/69、`pieceSize=52`、`boardWidth=300`），可**纯离线求解**。
5. **卡点**：`POST /shopApi/captcha/check` 已被服务端**独立频控**锁死，正确坐标也回 `67B「校验过于频繁」`，等待 170s 仍不通；同 IP 上 `order/status`/`generateToken`/`detail` 全程 200 正常 → 频控只挂这一个动作，窗口明显 > 3 分钟。

## 三档判据（必须分清，否则会把频控当坐标错）

| 响应 | 字节 | 含义 |
|---|---|---|
| `{"code":1,...,"data":{"trade_no":...,"status":N}}` | 92B | 订单存在（status 1=待发货 2=已关闭 4=已发货 5=已完成） |
| `{"code":0,"msg":"订单不存在"}` | 64B | 订单不存在 |
| `{"code":0,"msg":"校验过于频繁"}` | 67B | **captcha/check 被频控**，与坐标无关 |
| `{"code":0,"msg":"挑战已失效"}` | 64B | challengeId 不存在/已过期（伪造 ID 的对照档） |
| `{"code":1,"msg":"验证通过","data":{"captchaPass":...}}` | 107B | 滑块通过 |

## 前置条件

- 零 Cookie、零 Token、零账号。
- **通道铁律**：`curl --noproxy '*' --resolve www.16688.com.cn:443:<边缘IP>` 直连；走平台 mitm 代理（含 requests）对该域**恒 `TLS UNEXPECTED_EOF_WHILE_READING`**；即便自建 CONNECT + Basic 代理认证打通隧道，TLS 握手仍被边缘掐断。
- 串行 ≥3s；`trade_no` 必须单发（传数组回 500）。
- 单号格式 `FF + YYMMDD + 6 位序号`；实测 `FF261113 100000–100039` 共 40 发全 miss，**该段当日真实单密度极低**，盲枚举性价比差，优先用已确认存在的真值号段（如 `FF261110561528`）。

## 离线求解（无需打码平台）

1. `piece` 图是 RGBA，取 alpha 通道 `>40` 作 mask（约 1678 px，不规则拼图形状）。
2. `pieceTop` **不要写死**，直接用 `/shopApi/captcha/create` 本次回显值。
3. 打分函数：`bg` 与 `piece` 的梯度幅值图 `sqrt(gx^2+gy^2)`，在 `(top, top+ph) × (x, x+pw)` 窗口内取 mask 像素，做去均值归一化互相关，遍历 `x ∈ [0, boardWidth-pieceSize]` 取最大。
4. 四次实测：x=171(corr 0.9112) / 208(0.8819) / 100(0.8517) / 226(0.8949)，次优解恒为 x±1 且 corr 低 0.2 以上 —— 判据清晰。
5. 轨迹 27 点 ease-out：`x_i = round(sx*(1-(1-t)^3))`，末点强制等于 `sx`。

## 失败原因清单

- **`校验过于频繁`** = captcha/check 频控，不是坐标错、不是封号、不是接口挂。降频到 ≥10 分钟一发再试。
- **`挑战已失效`** = challengeId 用了旧的/伪造的；每次 check 必须配 create 刚发的 ID。
- **坐标偏 1–2px 即失败**，两法需交叉同点；轨迹末点 x 必须等于提交的 slideX。
- **`captchaPass` 单次消费**（KB#28096 已记）：一个 pass 只能打一次 `generateToken`。
- **`查询已失效，请重新验证`**（82B）= 没有有效的 `shop-order-token`；`订单不存在`（64B）才是真不存在，两者文案字节不同，先做三态对照。

## 影响边界（别越级主张）

本链可做到「订单存在性 + 支付状态」批量判别；读 37 字段订单对象（买家邮箱/QQ/微信）需要 `captchaPass → shop-order-token`，本轮被频控挡住**未取得任何 PII**；`unlockDelivery` 闸门校验真实支付流水号或买家邮箱验证码，自造值被业务层拒绝（「支付流水号错误」）—— 兑换凭证明文不在本链可及范围。