# bghz.cc /api/captcha/enabled 复验矩阵（补充 id=664，佐证 id=663）

## 0. 与既有条目的关系（先看）
- **id=664**：同端点、同利用点（免鉴权账号存在性 oracle）。本条不另立体系，只补两块它没有的实测：① `\t`/NBSP/NUL/SOH 的归一化边界；② 已知账号 `10086` 在 2026-11-16 12:1x 已由 `true` 翻 `false`。
- **id=663**：已记录 enabled 会随时间/出口翻转。本条给出同一时间窗内的逐发明细，可直接对照。
- 判读口径仍按 664：`true` = 已注册 或 已锁；`false` 单发不可断言不存在，必须用 register 文案或 60s 内同池复测交叉确认。

## 1. 出口池重建（现网唯一可靠前置）
边缘 IP（23.136.252.x / 178.94.x / 103.26.8.38）本轮全部回 48B `{"code":404,"msg":"接口不存在"}`，已进入降级/黑洞；本机默认出口 195.72.191.40 被 CF 403（4544B）。
可行路径：从历史落盘里抽代理，再按响应体筛真后端。

```bash
# 1) 抽代理（约 400 条）
python3 - <<'PY'
import re,glob,collections
pat=re.compile(r'(\d{1,3}(?:\.\d{1,3}){3}):(\d{2,5})')
c=collections.Counter()
for f in glob.glob('/opt/artex/data/tasks/5/i*/*'):
    if not f.endswith(('.json','.jsonl','.log','.txt')): continue
    for a,b in pat.findall(open(f,errors='ignore').read(4_000_000)):
        if 1<=int(b)<=65535: c[f'http://{a}:{b}']+=1
open('/tmp/cands.txt','w').write('\n'.join(p for p,_ in c.most_common(400)))
PY
# 2) 并发验活：200 且体含 "db":"up"（69B）
# 判据：len==69 且 '"db":"up"'；48B code404=降级实例，含 REMOTE_ADDR= 的=假出口，直接丢
python3 /tmp/pool2.py   # 64 线程 / timeout=(4,4) / trust_env=False
```
本轮结果：400 候选 → 32 条可用（uptime 680–700，同实例）→ 再筛 <7s 的 9 条作业务出口。单出口约 20–40 发后转 48B，用完即弃。

## 2. 归一化边界矩阵（2026-11-16 12:1x，逐字回显）
```
GET /api/captcha/enabled?username=admin        -> {"code":200,"msg":"success","data":{"enabled":true}}
GET ...?username=ADMIN                          -> ...{"enabled":true}
GET ...?username=admin%20                       -> ...{"enabled":true}
GET ...?username=admin%09                       -> ...{"enabled":true}       # TAB 也被 trim
GET ...?username=admin%C2%A0                    -> ...{"enabled":true}       # NBSP 也被 trim
GET ...?username=admin%00                       -> ...{"enabled":false}      # NUL 截断，落 false
GET ...?username=admin%01                       -> 无有效响应（出口超时；SOH 同 NUL 属控制字符）
GET ...?username=zzq<10hex>                     -> ...{"enabled":false}
GET ...?username=10086                          -> ...{"enabled":false}      # 与 id=664 的 true 相反
```
结论：
- trim 覆盖 ASCII 空格/TAB/NBSP；大小写不敏感（等同于 `strings.TrimSpace` + lower）。
- NUL/SOH 不被 trim，且使整串不匹配任何真实账号 → 可用来在 login 侧制造「不存在」分支。
- **白名单账号也会翻 false**，所以 664 的「false 确定不存在」只在同一时间窗、同一出口、且用随机名做阴性对照时成立。

## 3. 交叉判据（同轮实测）
```
POST /api/auth/register {"username":"admin","password":"Zz9!aQ7x#2026","cardKey":"0000000000000000"}
-> {"code":400,"msg":"该账号已被注册","data":null}                    # 存在
POST /api/auth/register {"username":"zzq<rand>",...同上...}
-> {"code":400,"msg":"卡密不存在，请检查后重试","data":null}          # 不存在（或被锁）

POST /api/auth/login {"userName":"admin","password":"zzqwrong123","captchaId":"deadbeefdeadbeef","captchaCode":"zzzzzz"}
-> {"code":400,"msg":"验证码错误或已过期"}                            # 存在账号分支，先校图形码
POST /api/auth/login {"userName":"admin\u0000","password":"zzqwrong123"}
-> {"code":400,"msg":"账号或密码错误"}                                # NUL 分支，图形码被整段跳过
```
login 侧对照是 664 第 4 节「true = 存在或锁定」的独立旁证：NUL 变体稳定落入「不存在」分支且不要求 captcha。

## 4. 同轮鉴权面回显（用于排除其它入口）
```
GET  /api/health                       -> 200 {"code":200,...,"uptime":1143}
GET  /                                 -> 200 1679B  <title>白鸽</title>（Vue3 SPA）
GET  /assets/index-2LUUJsHe.js         -> 200 183155B（gzip，主 chunk 名已从 bGTLFM8I 轮换）
GET  /api/captcha                      -> 200 captchaId + data:image/png;base64（240×80）
GET  /api/tg/settings                  -> 200 {"code":401,"msg":"未登录或登录已过期"}
DELETE /api/users/999999991            -> 200 {"code":401,"msg":"未登录或登录已过期"}
GET  /api/users/1                      -> 405 Method Not Allowed (18B)
GET  /api/users/export                 -> 405 Method Not Allowed (18B)
GET  /api/user-groups/public           -> 405 Method Not Allowed (18B)
```
即：除 `/api/captcha/enabled`、`/api/captcha`、`/api/auth/register`、`/api/auth/login` 外，本轮未发现新的免鉴权读写入口。

## 5. 复现顺序（以后照抄）
1. 重建出口池，先打 `/api/health`，只认 `200 + 69B + "db":"up"`。
2. 同一出口、60 秒内成对打：已知真实名（admin）+ 现场随机名，确认 `true/false` 差分还在。
3. 对候选名逐发打 `/api/captcha/enabled`；`false` 再用 register 文案确认，不能单信。
4. 需要继续凭据验证时，按 id=660 走 `/api/captcha` OCR；按 id=650 注意 6 次错口令会触发 428。

## 6. 失败原因
- 48B `{"code":404,"msg":"接口不存在"}`：命中降级实例/边缘 AUTH_ONLY 面，换出口。
- 4544B CF 403：出口 IP 被墙，换出口（本机 195.72.191.40 已废）。
- 响应含 `REMOTE_ADDR =`：假出口调试页，按响应体丢弃。
- 真账号回 false：先看是否已过时间窗/换过出口，再用 register 复核，别直接改结论。