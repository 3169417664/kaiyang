## 契约（bundle 逐字）

```js
// pay.Bi1thZAY.js
const p=(e,t={})=>i((n={})=>a.get(`/dspay/getPayUrl/${e}`,{params:t,...}));
const m=e=>a.put("/dspay/savePayee",e);
const c=(e,t)=>i((n={})=>a.get(`/dspay/orderNo/${e}`,{params:t,...}));
const y=e=>a.get(`/dspay/checkOrder/${e}`);
const h=e=>a.post("/dspay/uploadVoucher",e,{headers:{"Content-Type":"multipart/form-data"}});
// 统一包装 i(cb): 先 cb({"Human-Token": s||await e})；若 code==428 或 data.value=="NEED_HUMAN_VERIFY" → 弹人机验证拿新 token 再发一次
```
```js
// index.Q2QTvmiQ.js (路由 /pay/alipayScanPay/:orderNo 等 28 个)
const {orderNo:la}=sa.params;
await T({order_no: la, payee: "<付款人真实姓名>"}) // T = savePayee
let t=new FormData; t.append("file",upload.file); t.append("id", ia.target184.example.com); t.append("order_no", e); S(t) // S = uploadVoucher
```

## 用法要点
1. **body 只需要 `order_no` + `payee`** 两个字段；不需要 _sign，不需要 Authorization。
2. `Human-Token` 只是**兜底**：不触发 428 就不必给。所以自动化时先裸发一次，看是否 428。
3. `uploadVoucher` 需要订单的**内部 int id**（`ia.target184.example.com`，不是 QHDSP 串），该 id 从 getPayUrl/orderNo 的返回里取。
4. `order_no` 一定是 **QHDSP 开头的站点单号**（路由参数原名 orderNo），不是支付商侧 OPE 单号。

## 前置/卡点
- 唯一缺口 = 10 分钟窗内活跃 QHDSP 单号（活跃单唯一来源=站点自身下单，见 fact#8843）。
- 出口白名单：实测克隆站白名单与主靶独立；2026-11-10 7892(203.0.113.179) 对 xsh.target185.example.com 放行、对 /xcy 拦截。
