# 极验 GT3（slide3 / geetest_ant mobile）滑块自动化通过 runbook

## 0. 前置
- Linux + Xvfb（`Xvfb :99 & export DISPLAY=:99`），Playwright 启动 **headful** 完整 Chromium（不是 chromium_headless_shell），args:
  `--no-sandbox --disable-dev-shm-usage --disable-blink-features=AutomationControlled --lang=en-US --ignore-certificate-errors`
- Python: `pip install playwright opencv-python numpy`，`playwright install chromium`
- 出口 IP 固定（代理出口频繁变化会显著降低通过率）；Playwright 可带 `proxy={server,username,password}`
- 探针邮箱用 `@example.invalid` 之类无效域：既能走到发码接口，又不投真实邮箱

## 1. 拿到 gt / challenge（若有站点侧取票接口，先取一次做基线）
```
GET https://<host>/mapi/user/public/v3/captcha-info?_t=<ms>&type=geetest&login_name=d41d8cd98f00b204e9800998ecf8427e HTTP/1.1
Host: <host>
Referer: https://<host>/login/en-US/register
→ HTTP 200 {"code":0,"data":{"success":1,"new_captcha":true,"challenge":"4b3bf485...","gt":"a56a46bef4...","s_challenge":"","s_gt":""}}
```
`login_name` 常见传 md5(email) 或 md5("")=`d41d8cd98f00b204e9800998ecf8427e`；本站不校验，空 md5 也能取。

## 2. 触发滑块
页面内填无效邮箱 + 密码 → 勾选条款 → 提交表单；页面加载
`https://api.geevisit.com/get.php?is_next=true&type=slide3&gt=<gt>&challenge=<challenge>`
返回 `geetest_xxx({"gt":"...","challenge":"<challenge>4q","bg":"pictures/gt/.../bg/39c91c673.jpg","fullbg":"...","slice":"...","ypos":...})`。
控件特征类名：`geetest_holder geetest_mobile geetest_ant`；关键节点 `.geetest_canvas_bg / .geetest_canvas_fullbg / .geetest_canvas_slice / .geetest_slider_button / .geetest_slider_track / .geetest_result_tips`。

## 3. 缺口定位（canvas 像素，不用元素 rect）
- `getImageData` 取 bg / fullbg / slice 三块 canvas
- 缺口：`|bg[:,:,:3] - full[:,:,:3]|.max(axis=2) > 25`，只在两图 alpha>10 的区域算，`cv2.connectedComponentsWithStats(m, 8)` 取面积>=200、w>=8、h>=8 的最大连通域 → hole x（例：174）
- 碎片：slice 的 alpha>120 求 bbox → 静止 x（例：4）
- `dist_canvas = hole_x - piece_x`（例 170）；`scale = bg_rect.width / canvas.width`（例 258.14/260=0.9928）；`dist_css = dist_canvas*scale`（≈168.8）
- **不要** `.geetest_canvas_slice.getBoundingClientRect()`：该元素 rect 恒为整图，碎片是 canvas 内重绘
- 松手前复核：再读 slice alpha bbox 的 minx，应 ≈ hole_x

## 4. 拖动（CDP 鼠标事件）
```
x0 = btnRect.x + btnRect.w/2 ; y0 = btnRect.y + btnRect.h/2
mouseMoved(x0-5, y0+4) ; 50ms
mouseMoved(x0, y0)
mousePressed(left, x0, y0) ; 60~120ms
22~30 帧 ease-out: e = 1-(1-i/n)**U(2.0,2.6)，x = x0+dist*e+U(-0.3,0.3)，y = y0+U(-1.2,1.2)，每帧 6~14ms，随机 2 次 30~70ms 停顿
过冲 1.5~2.8px → 回拉 0.2~0.5px → 精确回正到 x0+dist
停留 150~300ms → mouseReleased(left, x0+dist, y0)
```
实测：`POST_RELEASE btnx=650.68`（位移 +110.2px ≈ dist_css），ajax.php 回
`{"success": 1, "message": "success", "validate": "a42dceb3...", "score": "1"}`，3/3 成功。

## 5. 取三件套
页面 `initGeetest` 包一层捕获 captchaObj，成功回调里 `captchaObj.getValidate()`：
```json
{"geetest_challenge":"f9960dcf685a9787e10daf2e5d2c57d14q",
 "geetest_validate":"a42dceb37787fc71cd9653038955702a",
 "geetest_seccode":"a42dceb37787fc71cd9653038955702a|jordan"}
```
（GT3 的 seccode 是 `validate|jordan` 硬编码尾，别自己算 md5。）

## 6. 票据是否真被采信的判据
带票打站点的发码/注册接口，对比无票基线：
- 无票：`{"code":20006001,"message":"Invalid captcha"}`
- 带票：业务码前移 → `{"code":20000021,"message":"send failed, please send again."}`（失败只因邮箱域无效）
若带票仍回 Invalid captcha → 站点做了二次校验（md5(challenge) 核对 / 服务端转发 verify），本打法到此为止。

## 7. 对照实验（用来区分失败原因，很重要）
| 变量 | 回显 | 含义 |
|---|---|---|
| 鼠标 + 正确距离 | `{"success":1,...}` | 通过 |
| 鼠标 + 错距 20px | `{"success":0,"message":"fail"}` (Position the piece in its slot.) | 服务端按位置判定 |
| 同一几何改 dispatchTouchEvent（has_touch=True + Emulation.setTouchEmulationEnabled） | `{"success":0,"message":"forbidden"}` (Try again in 3 seconds) | 事件通道被风控拒评，**不是距离算错** |

## 8. 失败常见原因
1. `forbidden` → 用了 touch 通道 / 出口 IP 被标记 / 浏览器指纹（headless_shell、webdriver=true）。先切鼠标通道再换 IP。
2. `fail` → 距离偏差：多半被 slice 的 rect 误导、scale 用错、或页面 DPR!=1 时未换算。
3. 一直没有 `success` 也一直没回包 → 滑块没被真正触发（表单校验档在前面：条款未勾、邮箱格式被本地拦）。
4. 每次都回 success 但业务接口仍 Invalid captcha → 站点把 challenge 与 session/cookie 绑定，浏览器上下文必须与提交业务请求同一会话（用同一 page 内 fetch 或导出 cookie）。
5. 报 `geetest_result_tips` 提示重新加载 → challenge 有效期约 1~2 分钟，拖前重新取一次图。

## 9. 参考实现（Playwright + CDP，节选）
```python
def mousemv(cdp, x, y, buttons=0, button="none"):
    cdp.send("Input.dispatchMouseEvent",
             {"type":"mouseMoved","x":round(x,1),"y":round(y,1),"button":button,"buttons":buttons})

def drag_mouse(cdp, x0, y0, dist):
    mousemv(cdp, x0-5, y0+4); time.sleep(0.05)
    mousemv(cdp, x0, y0); time.sleep(random.uniform(0.10,0.20))
    cdp.send("Input.dispatchMouseEvent",
             {"type":"mousePressed","x":round(x0,1),"y":round(y0,1),"button":"left","buttons":1,"clickCount":1})
    time.sleep(random.uniform(0.06,0.12))
    n = random.randint(22,30)
    pause = set(random.sample(range(6,n-4), 2))
    for i in range(1, n+1):
        u = i/float(n); e = 1-(1-u)**random.uniform(2.0,2.6)
        mousemv(cdp, x0+dist*e+random.uniform(-0.3,0.3), y0+random.uniform(-1.2,1.2), 1)
        time.sleep(random.uniform(0.006,0.014))
        if i in pause: time.sleep(random.uniform(0.03,0.07))
    mousemv(cdp, x0+dist+random.uniform(1.5,2.8), y0+random.uniform(-1,1), 1); time.sleep(0.04)
    mousemv(cdp, x0+dist+random.uniform(-0.5,-0.2), y0, 1); time.sleep(0.03)
    mousemv(cdp, x0+dist, y0, 1); time.sleep(random.uniform(0.15,0.30))
    cdp.send("Input.dispatchMouseEvent",
             {"type":"mouseReleased","x":round(x0+dist,1),"y":round(y0,1),"button":"left","buttons":0,"clickCount":1})

# 缺口
def calc(bg, full, sl):
    b = bg[:,:,:3].astype(np.int16); f = full[:,:,:3].astype(np.int16)
    d = np.abs(b-f).max(axis=2)
    valid = (bg[:,:,3]>10) & (full[:,:,3]>10)
    d = np.where(valid, d, 0)
    m = (d>25).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(m, 8)
    cs = [st[i][1:] for i in range(1,n) if st[i][4]>=200 and st[i][2]>=8 and st[i][3]>=8]
    cs.sort(reverse=True)              # 按面积降序 -> (x,y,w,h)
    hole = cs[0] if cs else None
    a = sl[:,:,3]; ys, xs = np.where(a>120)
    piece = (int(xs.min()), int(ys.min())) if len(xs) else None
    return hole, piece

# 取图（页面内）
JS_DUMP = r"""
()=>{const R=s=>{const e=document.querySelector(s);if(!e)return null;const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height];};
 const pick=s=>{const c=document.querySelector(s);if(!c)return null;const d=c.getContext('2d').getImageData(0,0,c.width,c.height);
   return {w:c.width,h:c.height,data:Array.from(d.data)};};
 return {bg:pick('.geetest_canvas_bg'),full:pick('.geetest_canvas_fullbg'),slice:pick('.geetest_canvas_slice'),
   rects:{bg:R('.geetest_canvas_bg'),slice:R('.geetest_canvas_slice'),btn:R('.geetest_slider_button'),track:R('.geetest_slider_track')}};}
"""

# captchaObj 捕获（add_init_script 里）
"""
(function(){var n=0;function hook(){try{
  if(window.initGeetest && !window.__gt_hooked){var oi=window.initGeetest;window.__gt_hooked=1;
    window.initGeetest=function(opts,cb){return oi.call(this,opts,function(obj){window.__gtObj=obj;
      var ov=obj.onSuccess;obj.onSuccess=function(){try{window.__gtValidate=obj.getValidate();}catch(e){}
        return ov&&ov.apply(this,arguments);};return cb&&cb(obj);});};}
 }catch(e){} if(n++<300) setTimeout(hook,100);} hook();})();
"""
```