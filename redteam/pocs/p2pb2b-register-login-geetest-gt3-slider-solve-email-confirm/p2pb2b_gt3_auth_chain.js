# p2pb2b.com：极验 GT3 滑块解算 → 注册 → 邮箱确认 → 登录（端到端造号）

## 0. 拓扑与判据
- 注册页 `https://p2pb2b.com/register/`（Next.js），提交 `POST https://p2pb2b.com/v2/register/new`（Laravel /v2 网关）
- 登录页 `/login`，`POST https://p2pb2b.com/v2/login`
- 两处人机闸门都是极验 GT3 slide：控件类 `geetest_holder geetest_mobile geetest_ant`，取图 `api.geetest.com/get.php?...&is_next=true`，出票 `api.geetest.com/ajax.php?...&w=<drag_distance>`
- 通过判据：ajax.php 回 `{"success":1,"message":"success","validate":"<32hex>","score":"10"}`
- 出口要求：Chromium `--no-proxy-server --proxy-bypass-list=*` 直连；经平台代理到 p2pb2b 会 TLS 挂起（全阴）

## 1. 注册链路（实测请求/回显）
```http
POST /v2/register/new HTTP/1.1
Host: p2pb2b.com
Content-Type: application/json

{"email":"<EMAIL>","password":"<REDACTED>","terms":true,"filterByLocation":"default",
 "referralId":"","projectId":null,"country":"DE",
 "geetest_challenge":"<getValidate().geetest_challenge>",
 "geetest_validate":"<getValidate().geetest_validate>",
 "geetest_seccode":"<validate>|jordan"}
→ 201 {"response":{"uuid":"<uuid>"},"status":201}
```
邮箱确认（token 不绑设备/会话，新上下文甚至 curl 都行）：
```http
POST /v2/register/confirmation/<token> HTTP/1.1
Host: p2pb2b.com
Content-Type: application/json

{}
→ 201 {"response":[],"status":201,"notification":"You are verified, Thanks"}
```
邮件里的入口形态：`https://p2pb2b.com/verify?token=<token>`，浏览器打开后前端自动发上面的 POST。

登录：
```http
POST /v2/login HTTP/1.1
Host: p2pb2b.com
Content-Type: application/json

{"email":"<EMAIL>","password":"<REDACTED>",
 "geetest_challenge":"...","geetest_validate":"...","geetest_seccode":"...|jordan"}
→ 201 {"response":{"two_fa":false,"is_unconfirmed_ip":false,"need_passkey":false,"token_web_socket":"..."}}
```
落地 cookie `p2pb2b_session`；验证：
```
GET /v2/user/info          → {"response":{"LOGINED":true}}
GET /v2/settings/session   → {"sessions":[{"id":"...","ipAddress":"<出口IP>","userAgent":"Desktop Linux Headless Chrome","isCurrent":true,"type":"web"}]}
GET /v2/kyc/status         → 真实账户数据
```
对照：未确认邮箱 → 同凭据+有效票登录返回
`{"status":405,"warning":"You don't have such permissions to visit this page, please confirm your email address"}`（口径是邮箱门，不是口令错）。

## 2. 缺口定位（页面内 canvas；不要用 slice 元素 rect）
- 模板：`.geetest_canvas_slice` alpha>120 的 bbox → (minX,minY,tw,th)；alpha>200 的像素作 RGB 模板
- 一路：在 fullbg 上滑窗搜最小 RGB 差均值 → tmplX
- 二路：只在拼图行带 [ty-3, ty+th+3] 内对 |full-bg|>70 计数列，超过 0.30*rows 的连续段即缺口 run
- 选择：run 与 tmplX 距离≤12 且 len≥max(12,tw*0.4) → 用 run 起点；否则用 tmplX
- CSS 距离：`dx = x * (bg.getBoundingClientRect().width / bg.width)`（本实例 ≈ *0.9928）

## 3. 拖动（page.mouse，勿用 touch）
move→down→32~41 帧 ease-out `1-(1-t)^3`，每帧 ±1.4px 抖动、9~27ms→过冲 +2px→回 -0.6px→停 150ms→up。
同一几何用 touch 通道会被风控回 forbidden，别误判为距离算错。

## 4. 参考脚本（注册；登录把 URL/按钮文案换掉即可）
```js
const { chromium } = require('playwright');
const BASE='https://p2pb2b.com';

function attach(page){
  const st={getData:null,verifyRes:null};
  page.on('response', async r=>{
    const u=r.url(); if(!/gee(test|visit)\.com\//.test(u)) return;
    let b=''; try{ b=await r.text(); }catch(e){}
    const parse=()=>{b=b.trim();const i=b.indexOf('('),j=b.lastIndexOf(')');return JSON.parse(i>=0&&j>i?b.slice(i+1,j):b);};
    if(/\/get\.php/i.test(u)&&/is_next=true/.test(u)){ try{st.getData=parse();}catch(e){} }
    if(/ajax\.php/i.test(u)&&/w=/.test(u)){ try{st.verifyRes=parse();}catch(e){} }
  });
  return st;
}

async function compute(page){ return page.evaluate(()=>{
  const q=s=>document.querySelector(s);
  const bg=q('.geetest_canvas_bg'), fb=q('.geetest_canvas_fullbg'), sl=q('.geetest_canvas_slice');
  if(!bg||!fb) return {err:'no canvas'};
  const W=fb.width,H=fb.height;
  const fd=fb.getContext('2d').getImageData(0,0,W,H).data;
  const bd=bg.getContext('2d').getImageData(0,0,bg.width,bg.height).data;
  let tw=0,th=0,ty=0,tX=-1,tScore=1e18;
  if(sl){
    const sd=sl.getContext('2d').getImageData(0,0,sl.width,sl.height).data, sw=sl.width, sh=sl.height;
    let minX=1e9,maxX=-1,minY=1e9,maxY=-1;
    for(let y=0;y<sh;y++)for(let x=0;x<sw;x++)if(sd[(y*sw+x)*4+3]>120){if(x<minX)minX=x;if(x>maxX)maxX=x;if(y<minY)minY=y;if(y>maxY)maxY=y;}
    tw=maxX-minX+1; th=maxY-minY+1; ty=minY;
    const px=[];
    for(let y=0;y<th;y++)for(let x=0;x<tw;x++){const si=((minY+y)*sw+(minX+x))*4;if(sd[si+3]>200)px.push([x,y,sd[si],sd[si+1],sd[si+2]]);}
    let best={x:-1,s:1e18};
    for(let gx=0;gx<=W-tw;gx++){let s=0;for(const [x,y,r,g,b] of px){const fi=((minY+y)*W+(gx+x))*4;s+=Math.abs(fd[fi]-r)+Math.abs(fd[fi+1]-g)+Math.abs(fd[fi+2]-b);}s/=px.length;if(s<best.s)best={x:gx,s};}
    tX=best.x; tScore=Math.round(best.s);
  }
  const y0=Math.max(0,ty-3), y1=Math.min(H,ty+th+3), colCnt=new Array(W).fill(0);
  for(let y=y0;y<y1;y++)for(let x=0;x<W;x++){const i=(y*W+x)*4;const d=Math.abs(fd[i]-bd[i])+Math.abs(fd[i+1]-bd[i+1])+Math.abs(fd[i+2]-bd[i+2]);if(d>70)colCnt[x]++;}
  const rows=y1-y0, thr=rows*0.30, runs=[]; let s=-1;
  for(let x=0;x<=W;x++){const hot=x<W&&colCnt[x]>thr;if(hot&&s<0)s=x;if(!hot&&s>=0){runs.push([s,x-1,x-s]);s=-1;}}
  return {W,H,tmplX:tX,tmplScore:tScore,tw,th,ty,runs,cssW:bg.getBoundingClientRect().width};
});}

function choose(c){
  if(!c||c.err) return {x:-1};
  if(c.runs&&c.tmplX>=0){
    let best=null,bd=1e9;
    for(const [s,e,len] of c.runs){
      if(len>Math.max(80,c.tw*2.2)) continue;
      const dist=(c.tmplX>=s-6&&c.tmplX<=e+6)?0:Math.min(Math.abs(s-c.tmplX),Math.abs(e-c.tmplX));
      if(dist<bd||(dist===bd&&best&&len>best.len)){bd=dist;best={s,e,len,dist};}
    }
    if(best&&best.dist<=12&&best.len>=Math.max(12,c.tw*0.4)) return {x:best.s};
  }
  return {x:c.tmplX};
}

async function drag(page,dx){
  const btn=await page.locator('.geetest_slider_button').first().boundingBox();
  const sx=btn.x+btn.width/2, sy=btn.y+btn.height/2;
  await page.mouse.move(sx,sy); await page.waitForTimeout(300+Math.random()*320);
  await page.mouse.down(); await page.waitForTimeout(230+Math.random()*180);
  const steps=32+Math.floor(Math.random()*10);
  for(let i=1;i<=steps;i++){
    const t=i/steps, e=1-Math.pow(1-t,3);
    await page.mouse.move(sx+dx*e+(i<steps?(Math.random()-0.5)*1.4:0), sy+(Math.random()-0.5)*2, {steps:2});
    await page.waitForTimeout(9+Math.random()*18);
  }
  await page.mouse.move(sx+dx+2,sy+0.5,{steps:2}); await page.waitForTimeout(110);
  await page.mouse.move(sx+dx-0.6,sy,{steps:2}); await page.waitForTimeout(150);
  await page.mouse.up();
}

(async()=>{
  const [addr,pass] = process.env.CREDS.split('|');       // email|password
  const browser=await chromium.launch({headless:true,args:['--no-sandbox','--disable-blink-features=AutomationControlled','--no-proxy-server','--proxy-bypass-list=*']});
  const ctx=await browser.newContext({viewport:{width:1366,height:900},locale:'en-US'});
  await ctx.addInitScript(()=>{Object.defineProperty(navigator,'webdriver',{get:()=>undefined});});
  const page=await ctx.newPage();
  const st=attach(page);
  let regResp=null;
  page.on('response', async r=>{ if(/register\/new/i.test(r.url())){ try{regResp={status:r.status(),body:(await r.text()).slice(0,600)};}catch(e){} } });

  const fill=async()=>{
    await page.locator('#BaseInputId-authForm-email').fill(addr);
    await page.locator('#BaseInputId-authForm-password').fill(pass);
    await page.evaluate(()=>{const c=[...document.querySelectorAll('input[type=checkbox]')].find(x=>x.offsetParent!==null);if(c&&!c.checked)c.click();});
    // 国家选择：点击 [class*=countryChoose] → type "Germany" → 点 .MuiDialog-container button:has-text("Confirm")
  };

  await page.goto(BASE+'/register/',{waitUntil:'domcontentloaded',timeout:45000});
  await page.waitForTimeout(4200); await fill();
  let solved=false;
  for(let attempt=0;attempt<4&&!solved;attempt++){
    st.verifyRes=null;
    await page.locator('button:has-text("Sign Up")').first().click().catch(()=>{});
    try{ await page.waitForSelector('.geetest_slider_button',{timeout:15000}); }catch(e){}
    if(!(await page.locator('.geetest_slider_button').count())) continue;
    await page.waitForTimeout(2300);
    const c=await compute(page), pick=choose(c);
    await drag(page, pick.x*(c.cssW/c.W));
    await page.waitForTimeout(4200);
    solved = !!(st.verifyRes && String(st.verifyRes.success)==='1');
    console.log('ATTEMPT',attempt,JSON.stringify({tmplX:c.tmplX,runs:c.runs,pick,verify:st.verifyRes,regResp}));
    if(!solved){ await page.goto(BASE+'/register/',{waitUntil:'domcontentloaded'}); await page.waitForTimeout(4200); await fill(); }
  }
  await page.waitForTimeout(2500);
  if(solved&&!regResp){ await page.evaluate(()=>{const b=[...document.querySelectorAll('button')].find(x=>/sign up/i.test(x.innerText||''));if(b)b.click();}); await page.waitForTimeout(7000); }
  console.log('REG',JSON.stringify({solved,regResp}));
  await browser.close();
})();
```
登录只需：`page.goto(BASE+'/login')`、填同一组选择器、按钮 `Log in`，成功后 `page.evaluate(fetch('/v2/user/info',{credentials:'include'}))` 看 LOGINED。

## 5. 判据 / 失败原因
| 现象 | 含义 |
|---|---|
| ajax.php {"success":1,"validate":"32hex"} | 出票成功，可拿去提交业务接口 |
| 注册回 201 带 uuid | 票据被后端采信，人机校验失效 |
| 未验证邮箱登录 405 + "please confirm your email address" | 这是邮箱门，不是口令错；先完成 confirmation |
| verify success 但注册仍报 captcha/校验失败 | challenge 与页面会话绑定，必须同一 page/context 内提交（或导出 cookie） |
| 一直没滑块 / 全无响应 | 表单前置校验（条款、邮箱格式、国家未选）；或走了代理导致 TLS 挂起 |
| 拖动后回 fail | 距离错：slice 的 rect 不能当碎片位置、scale 未按 bgRect.width/canvas.width 换算 |
| 拖动后回 forbidden | 用了 touch 通道或被风控标记，换鼠标通道/换出口 |

## 6. 影响面
注册/登录的反自动化校验形同虚设，配合一次性邮箱可批量造号并取得真实认证会话（能读 settings/session、kyc/status 等私有面）。