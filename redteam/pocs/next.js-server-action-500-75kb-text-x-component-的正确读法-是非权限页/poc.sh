# Next.js Server Action 守卫存在性的 2 发判据

## 现象
Next-Action 直调后台写型 action，返回 HTTP 500 + 约 75KB `text/x-component`。
容易被读成两件错事之一：
- 错读 A：「500 = 参数校验失败，说明参数进了业务层」→ 误判为可能越权。
- 错读 B：「没有 303 + x-action-redirect 头 = 没有守卫」→ 误判为未授权可达。

## 真相
75KB 是 `/[locale]/admin/<page>` 的**完整 RSC 渲染**：含 `<title>` / description / keywords meta、
完整 admin UI i18n 词条集、以及 OutletBoundary 结构。真正表示拦截的是正文**尾部**的 digest 行：
```
e:E{"digest":"NEXT_REDIRECT;replace;/admin/no-permission;307;"}
9:E{"digest":"NEXT_REDIRECT;replace;/no-permission;307;"}
```
即 no-permission 守卫以「RSC 内 NEXT_REDIRECT digest」承载，不走 HTTP 303 头。

## 判据（决定性）
同页同通道打 2 发，只改 payload 类型：
- 臂1：真实业务参数 `0=[{"orderNo":"<real>","locale":"zh"}]`
- 臂2：垃圾类型 `0=["<uuid>"]`（必然类型不符，若参数解析先执行会产生不同校验错误）

比对 `grep -a -b -o "NEXT_REDIRECT;replace;/[a-z-]*no-permission" arm1.b arm2.b`：
- **两臂 guard 字节偏移相同 + 尾部同构 + digest 首行 digest id 相同** ⇒ 守卫先于参数解析，action 不可达，判负。
- 两臂长度/尾部结构有差 ⇒ 参数确实进了 handler，才值得继续。

## 附带的业务侧交叉复核（写型 action 必做）
无论服务端回什么都去读一次目标对象真实状态，逐字节 cmp before/after：
```
POST /api/order/lookup {"type":"orderNo","query":"<own order>"}   # before
<hit the action>
POST /api/order/lookup {"type":"orderNo","query":"<own order>"}   # after，cmp -s 两文件
```
若 status/paidAt 零变化，说明 handler 确实没执行，与上面的守卫判据互相印证。

## 教训
toggle 类写型 action（toggleXxxActivation）即便打穿也只会翻转「激活态」，与「支付态(paidAt)」是两套正交维度；
不要把「激活 toggle 通了」当成「订单变已支付」的因果前提，读卡密/凭证类接口由 paid 态单独控制。