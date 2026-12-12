# GeeTest v4 icon 图验全自动通过（零样本分割 + 旋转/尺度不变形状匹配）

## 一句话结论
不需要第三方打码 API、不需要训练、不需要目标的账号/会话：本地加载**真 SDK**（gt4.js），对每个新鲜 lot 用零样本分割提出候选图标块，再用旋转/尺度不变形状匹配把 3 枚 128×128 顺序 prompt 定到候选上，映射到 `.geetest_bg` 的 rect 后逐个点击 + 点 OK，服务端 `/verify` 回 `result:"success"`，产出完整四元组。

本文所有 host 用 `<APP_HOST>` 表示被验证码保护的业务站；真正的判定端点只有 geetest 自家两域。全部过程对业务站**零真实请求**（导航由本地 fulfill）。

---

## 判据（缺一不成立）
`/verify` 的 JSONP 回包里同时满足：
- 外层 `status:"success"`
- `data.result:"success"` 且 `data.fail_count:0`
- `data.seccode` 含 `captcha_id / lot_number / pass_token / gen_time / captcha_output` 五项，`captcha_output` 约 490 字符 base64url
- 页面提示 `"x.x s. You beat NN% of users"`，`cap.getValidate()` 返回同一组值

反证条件：同 lot 用本管线三点后 `/verify` 回 `result=fail`，或 `marks=3` 却根本不发 `/verify` —— 实测 3/3 lot 均相反。

---

## 前置条件
1. 能直连 `static.geetest.com`（SDK 与静态资源）和 `gcaptcha4.geetest.com`（`/load`、`/verify`）。
2. 本机 Playwright + Chromium（headful 更稳；部分版本 headless 下 SDK 的 `check_device` 会产生差异）。
3. python：`numpy`、`opencv-python`、`onnxruntime`，以及 **SlimSAM-77-uniform 量化 ONNX** 与配套 `sam_lib.get_sessions()/amg()`、`match_lib.match()`。
4. 知道目标站点的 `captcha_id`（前端 `initGeetest4({captchaId:"..."})` 或登录页 JS/HTML 里取）。
5. 不需要业务站的账号、Cookie、会话；**也不要**向业务站发真实请求。

---

## 步骤 0 · 起一个"假页面"，但保持业务站 origin
SDK 会校验 Origin/Referer 与初始化参数。做法：Playwright 导航到 `https://<APP_HOST>/harness`（一个必然不存在的路径），用 `ctx.route("**/*")` 把这条导航 **本地 fulfill** 成下面的 HTML。

```html
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>harness-local</title>
<script src="https://static.geetest.com/v4/gt4.js"></script>
<style>body{margin:0;background:#fff}#cap{position:absolute;left:20px;top:20px}</style>
</head><body>
<div id="cap"></div>
<script>
window.__state={cap:CAP_PH, inited:false, errs:[]};
window.__logs=[];
(function(){
  function L(m){try{window.__logs.push(String(m))}catch(e){}}
  window.onerror=function(m,s,l,c,e){L('onerror:'+m+' @'+s+':'+l)};
  try{
    if(typeof initGeetest4!=='function'){L('initGeetest4 missing');return;}
    initGeetest4({captchaId:CAP_PH, product:'bind', language:'en'}, function(cap){
      window.__cap=cap; window.__state.inited=true; L('callback');
      try{cap.appendTo('#cap');}catch(e){L('appendTo:'+e)}
      try{cap.onReady(function(){window.__state.ready=true;L('onReady')});}catch(e){}
      try{cap.onSuccess(function(){window.__state.success=true;try{window.__state.validate=cap.getValidate()}catch(e){};L('onSuccess')});}catch(e){}
      try{cap.onError(function(e){window.__state.error=JSON.stringify(e);window.__state.errs.push(JSON.stringify(e));L('onError:'+JSON.stringify(e))});}catch(e){}
      try{cap.onBoxShow(function(){window.__state.boxshow=true;L('onBoxShow')});}catch(e){}
      setTimeout(function(){try{cap.showBox();L('showBox called')}catch(e){L('showBox:'+e)}}, 400);
    });
  }catch(e){L('init:'+e)}
})();
</script></body></html>
```

`CAP_PH` 用 `json.dumps(captcha_id)` 替换。`product:'bind'` 与业务站的接入方式一致即可（`bind`/`popup` 都行；`bind` 不会自己关窗，便于后续取 `getValidate()`）。

---

## 步骤 1 · 路由策略（决定成败的一半）

```python
STATIC_HOSTS = ("static.geetest.com", "static.geevisit.com")
API_HOSTS    = ("gcaptcha4.geetest.com", "gcaptcha4.geevisit.com", "gcaptcha4.gsensebot.com")

def handler(route):
    url = route.request.url
    host = url.split("/")[2].split(":")[0].lower()
    if url.startswith("https://<APP_HOST>"):
        record_bd_hit(url)                       # 逐条记账，用于自证零泄漏
        if route.request.is_navigation_request() and route.request.resource_type == "document":
            route.fulfill(status=200, content_type="text/html; charset=utf-8", body=HARNESS_HTML)
        else:
            route.fulfill(status=404, content_type="application/json", body='{"local":true}')
        return
    if host in STATIC_HOSTS:
        # 磁盘缓存优先（<sha1(url)>.bin + .meta.json），miss 则 route.fetch 重试 3 次（退避 1/2/4s）
        ...
        return
    if host in API_HOSTS:
        route.continue_()                       # /load 与 /verify 必须是真请求
        return
    route.abort()
```

要点：
- `route.fetch` 继承**浏览器上下文**的代理。不设代理时 `static.geetest.com` 常见 `ERR_CONNECTION_CLOSED`（本项目上一轮 12 个资源全失败、设了代理后本轮 0 失败的差异就在这里）。
- SDK 资源（gt4.js 约 15.9KB、gcaptcha4.js 约 1.05MB、css、i18n、sprite）缓存后每轮可复现，避免重复拉大文件拖慢节奏。
- 业务站的命中记录只应出现「每次导航 1 条 `/harness`」；出现别的即说明泄漏。

---

## 步骤 2 · 取一个新鲜 lot

```
GET https://gcaptcha4.geetest.com/load?callback=geetest_<ts>&captcha_id=<CAP>&challenge=<uuid>&client_type=web&lang=en
```
回包（约 2.5KB）关键字段：
- `captcha_type: "icon"`
- `imgs`: `captcha_v4/policy/<policy>/icon/<id>/<date>/<32hex>.jpg`（背景，300×200）
- `ques`: 3 个 `static_resources/icon/<date>/<category>/<32hex>.png`（128×128 RGBA）
- `payload` / `process_token` / `pt` / `lt`：后续 `/verify` 由 SDK 自己拼，**不要手工构造**

`ques` 的数组顺序就是**点击顺序**（服务端按顺序核对），匹配时不能打乱。

---

## 步骤 3 · 素材离线化
```
bg  : https://static.geetest.com/<imgs>      → 200, 41~46KB, image/jpeg, 300x200
q[i]: https://static.geetest.com/<ques[i]>   → 200, 0.9~2.4KB, image/png, 128x128 RGBA
```
下载要带重试（3 次、退避 0.8/1.8/3.0s，且判据是 `status==200 and len(body)>100`）；用浏览器上下文的 `ctx.request.get` 以便复用同一出口。

---

## 步骤 4 · 视觉管线（关键参数）

```python
cands  = amg(img, enc, dec, g=16, score_thr=0.70, stab_thr=0.70,
             dedup_iou=0.90, area_min=250, area_max=20000)
masks   = [c["mask"] for c in cands]
prompts = [load_alpha(p) for p in qfiles]      # alpha>40 → uint8 mask
asg, S  = match(masks, prompts)                # 旋转/尺度不变形状匹配
# asg: [(prompt_idx, cand_idx, score, (x, y)), ...]  3 项
```

- `g=16`：16px 网格点提示，对 300×200 的小图足够，分割耗时约 11s/张。
- `score_thr / stab_thr = 0.70`：图标库存在大量同形物（球、工具、罐子），阈值降到 0.5 会引入误配。
- **几何自检（必须做，一个 lot 只有一次 verify 机会）**：
  - 任意两点距离 ≥ 22px
  - 单点 score ≥ 0.50，三点均值 ≥ 0.62
- 实测 t4_00：126 个候选，`pts=(152.5,38.5)(237.2,129.8)(32.6,86.2)`，`scores=0.745/0.702/0.781`，两两距离 `124.5/129.0/209.2`，均值 0.743。
- 对照：t3_00 因 `min score 0.492` 被主动弃投（换 lot，不浪费 verify）。

---

## 步骤 5 · 点击映射（最容易翻车的一步）

```python
rct = page.evaluate("""() => {
  const bg=document.querySelector('.geetest_bg'); const r=bg.getBoundingClientRect();
  return {x:r.x,y:r.y,w:r.width,h:r.height};
}""")
sx, sy = rct["w"]/300.0, rct["h"]/200.0          # 实测 ≈ (0.9557, 0.9561)
screen = [(rct["x"]+px*sx, rct["y"]+py*sy) for px,py in pts]
```

- 不要用 CSS `width` 假设，也不要掺 `devicePixelRatio`；`.geetest_bg` 的 rect 与 natural 尺寸两个方向**分别**取比值。
- 每次点击：`move(x-28, y-21)` → `move(x, y)` → `down` → 60ms → `up` → 等 ~420ms；真实鼠标事件序列。
- 每次点击后读可见 `.geetest_square_mark` 数量，应为 **1 → 2 → 3**。
- 三点落齐后 `.geetest_submit_tips`（文案 `OK`）的 `pointer-events` 由 `none` 变 `auto` —— 这是「SDK 认可 3 次点击已就位」的客户端信号。再点它触发 `/verify`。

---

## 步骤 6 · /verify 判定与四元组

SDK 自己发出的请求形如：
```
GET https://gcaptcha4.geetest.com/verify?callback=geetest_<ts>&captcha_id=<CAP>&client_type=web
    &lot_number=<32hex>&payload=<base64url ≈1.5KB>&process_token=<64hex>
    &payload_protocol=1&pt=1&w=<长hex>
```
只需 `page.on("response")` 拦截并解析 JSONP：

```
geetest_<ts>({"status":"success","data":{
  "lot_number":"<32hex>","result":"success","fail_count":0,
  "seccode":{"captcha_id":"<CAP>","lot_number":"<32hex>",
             "pass_token":"<64hex>","gen_time":"<10 位 epoch>",
             "captcha_output":"<~492 字符 base64url>"},
  "score":"4","payload":"...","process_token":"...","payload_protocol":1}})
```

四元组 = `lot_number / pass_token / gen_time / captcha_output`（+ `captcha_id`）。交回业务站时按业务侧字段名映射（常见 `{captchaOutput, genTime, lotNumber, passToken}`，外加业务自己的图验 token 头）。

时间线（实测）：分割 ≈ 10.8s，交互相应 ≈ 10s/lot，`gen_time` 到 `/verify` 命中同秒级。**四元组 TTL 很短，必须现取现投**。

---

## 步骤 7 · 失败模式对照表

| 现象 | 原因 | 处置 |
|---|---|---|
| SDK 资源 200 但 `ERR_CONNECTION_CLOSED` / `failed` 一堆 | 浏览器没走代理，`route.fetch` 直连被拒 | 给 `chromium.launch(proxy=...)` 设代理；重试用 3 次退避 |
| `onReady/onBoxShow` 不出现，`initGeetest4 missing` | gt4.js 没加载到 / `captchaId` 错 / Origin 与站点不符 | 检查 route 是否把 static 放行；导航 URL 保持业务站 origin |
| `marks` 停在 0 或 1 | 坐标不在 bg 上：rect 取错、页面 zoom、响应式缩放 | 重新取 rect，用 `rect/natural` 双方向比值，别用 dpr |
| `marks=3` 但 18s 内没有 `/verify` | **SDK 客户端几何前置门**（实测固定三点近共线时 marks=3、OK 可点，就是不提交） | 属负控结论，不是服务端拒绝；换 lot 或用真实分割点 |
| `/verify` 回 `result=fail` | 坐标错 或 prompt 顺序错 | `fail_count` 会递增；丢弃该 lot，重新 `/load`，不要在同一 lot 反复 verify |
| 反复验证同一 lot | SDK 一个 lot 只允许一次 | 每次 verify 前重新取 lot |

---

## 负控（重要，避免误判）
非 SAM 的固定点方案：第 2 轮三点近共线，`marks=3`、`OK` 的 `pe=auto`，但 18s 内**未发出** `/verify`。结论是 SDK 有客户端几何前置门（对点击分布做合理性检查），因此「点击被接受」不能只看 marks 数，必须以 `/verify` 回包为准。随机但非共线的三点是否也会被判 success 未测，不作结论。

---

## 与业务侧策略的解耦
本能力只依赖 geetest 自家可达，与业务站的 Cloudflare/WAF/地区封禁完全解耦。意味着后台登录的唯一人机门由「解不开」变成「可稳定产出新鲜四元组」，后续只剩两个约束：
1. 四元组的 TTL（现取现投）；
2. 一个能落到业务应用层的出口。

---

## 实测记录（脱敏）
- 目标 captcha_id：`a66ca6079e639c860d322fbf96ebcccb`（icon 题面，`product:'bind'`，`language:'en'`）
- 3 个 lot 全 success：
  - `95984be0…`：pts=(152.5,38.5)(237.2,129.8)(32.6,86.2)，scores=0.745/0.702/0.781，`result=success/fail_count=0/score=4`，`captcha_output` 492 字符
  - `18a70eaa…`：同形 success，页面 "2.1 s. You beat 96% of users"
  - `93d5f7c7…`：同形 success
- 资源：t3 轮 cache_hit=21 / fetched=12（全部 tries=1）/ failed=0；t4 轮 cache_hit=7 / fetched=4 / failed=0
- 业务站请求记录：仅每条导航 1 条 `https://<APP_HOST>/harness`（本地 fulfill），无其它
- 落盘：`lots/{t3_01,t3_02,t4_00}/` 下 `bg.jpg`、`q0-2.png`、`verify_req.json`、`verify_body.txt`、`tuple.json`、`after_ok.png`

---

## 复跑清单
1. `pip install playwright numpy opencv-python onnxruntime`；`playwright install chromium`
2. 准备 SlimSAM-77-uniform 量化 ONNX + `sam_lib.py`（`get_sessions()/amg()`）+ `match_lib.py`（`match()`）
3. 改 `CAP = "<目标 captcha_id>"`，把 `https://<APP_HOST>` 换成业务站域名（仅用于 origin，不会真访问）
4. `python run_verify.py 3 t1`；看 `summary_t1.json` 里 `outcomes` 是否含 `VALIDATE_OBTAINED`，`stats.bd_hits` 是否只有 harness 一条
5. 拿到 `tuple.json` 后立刻投递到业务接口（TTL 敏感）