// node cf_solve.js https://konfserv.oyunfor.com/
const { chromium } = require('/root/.npm/_npx/86170c4cd1c5da32/node_modules/playwright');
const fs = require('fs');
function proxyFromEnv(){const u=new URL(process.env.HTTPS_PROXY||process.env.HTTP_PROXY||'');if(!u.hostname)return undefined;return {server:`${u.protocol}//${u.hostname}:${u.port}`,username:decodeURIComponent(u.username||''),password:decodeURIComponent(u.password||''),bypass:'*.oyunfor.com,*.cloudflare.com,challenges.cloudflare.com'};}
const rules = ['konfserv.oyunfor.com','www.wiki.oyunfor.com'].map(h=>`MAP ${h} 104.20.16.148`).join(', ');
(async()=>{
  const browser=await chromium.launch({headless:false,executablePath:'/root/.cache/ms-playwright/chromium-1255/chrome-linux64/chrome',proxy:proxyFromEnv(),args:['--no-sandbox','--disable-blink-features=AutomationControlled','--disable-dev-shm-usage',`--host-resolver-rules=${rules}`]});
  // 关键：不要设置 userAgent，让浏览器用原生 UA
  const ctx=await browser.newContext({locale:'tr-TR',ignoreHTTPSErrors:true,viewport:{width:1366,height:950},timezoneId:'Europe/Istanbul'});
  const page=await ctx.newPage();
  await page.goto(process.argv[2]||'https://konfserv.oyunfor.com/',{waitUntil:'domcontentloaded',timeout:45000}).catch(()=>{});
  for(let i=0;i<40;i++){
    await page.waitForTimeout(3000);
    const t=await page.title().catch(()=>'');
    if(!/Just a moment|Bir dakika|Güvenlik doğrulaması|Attention/i.test(t)) break;
  }
  const ck=(await ctx.cookies()).filter(c=>c.name==='cf_clearance');
  console.log(JSON.stringify(ck));
  fs.writeFileSync('clearance.json',JSON.stringify(await ctx.cookies(),null,1));
  await browser.close();
})();
// 之后：curl --noproxy '*' --resolve host:443:104.20.16.148 -A "$(node -e 'console.log(require("playwright").chromium.executablePath())' >/dev/null; echo 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36')" -b "cf_clearance=<value>" https://host/