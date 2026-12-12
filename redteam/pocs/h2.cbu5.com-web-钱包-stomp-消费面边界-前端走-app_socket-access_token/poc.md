## 关键代码（index-d00198dd.js）

```js
static init(){ return new Promise(async t=>{
  const [n,r] = await Promise.all([aB.get(aB.TOKEN), SV.API_URL]);
  if(!n) return t(!1);                                  // 没登录不连
  let o = `/app_socket?access_token=${n.split(" ")[1]}`;
  this.socket = new w$(o);                              // SockJS
  this.stompClient = E$.over(this.socket,{debug:!1});
  ...
})}
subscribeToOrderChat(t,n)   -> stompClient.subscribe(`/user/topic/reply/${t}`)
subscribeToOrderNotice(t,n) -> stompClient.subscribe(`/user/topic/order-notice/${t}`)
subscribeToPush()           -> stompClient.subscribe(`/user/topic/notice-overall`)
```

与前序 finding766 在 acemd `/chat/public` 观察到的生产目的地模板完全一致（同一 Spring 应用协议族），但 Web 侧走的是鉴权端点 `/app_socket`。

## notificationListener 渲染边界（无 XSS/跳转）

```js
const t=e.extras; const n=new vK(t);       // type/url/content
n.type.action();                            // 仅内置枚举动作
const r=S$.parseUrl(n.url);
if(r.url===EM.OrderDetail){                 // 只有订单详情分支
  ... jb({title, message:i, confirmButtonText:a, ...})   // vant 文本对话框
}
```
- 未把 `url` 赋给 `window.location`，`content` 也不走 `v-html`。
- 因此向 `/user/topic/notice-overall` 注入伪造内容最多造成文本弹窗欺骗（钓鱼文案），不构成本域 XSS/开放重定向。

## 可达性实测

```bash
curl -s --noproxy '*' -i https://h2.cbu5.com/app_socket/info
# HTTP/2 401  www-authenticate: Basic realm="Realm"
curl -s --noproxy '*' "https://h2.cbu5.com/app_socket/000/artextest02/eventsource?access_token=fake"
# 500 {"code":599,"message":"网络不佳，请切换网络或下载最新版本【cbpayzf.com】"}
```

要验证「acemd 匿名 SEND → 已登录 Web 用户订阅端」需一枚真实用户 access_token：

1. 用 token 打开 `https://h2.cbu5.com/app_socket/000/<sess>/eventsource?access_token=<tok>`，CONNECT 成功；
2. SUBSCRIBE `/user/topic/order-notice/<自造 orderId>`；
3. 从 `http://acemd.vadkm2am94map.com/chat/public/000/<sessB>/xhr_send?uuid=<任意>` SEND 同一字面 destination；
4. 若 app_socket 端收到 MESSAGE ⇒ 两处共用 broker，匿名注入可直达已登录 Web 用户；否则不成立。

注意：h2 API 面（/api/*）对裸请求统一回 `{"code":599}`，必须按前端协议带设备信息/签名（或 AES 信封）才能取 token；`/api/auth/oauth/token` 用 Basic app:123456 / 365:96F4D6gfq1zYrw4 直连均 500，不要据此判定凭据失效。