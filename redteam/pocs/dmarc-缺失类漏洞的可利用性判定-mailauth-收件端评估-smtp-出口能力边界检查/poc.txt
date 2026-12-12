// 用法：node dmarc_spoof_assess.js  （依赖 npm i mailauth@4；spoof.eml 放在同目录）
// spoof.eml 示例头：
//   From: "Bitbaby" <noreply@bitbaby.com>
//   To: <自建邮箱>
//   Subject: Security alert
//   MIME-Version: 1.0
//   Content-Type: text/html; charset=utf-8
//   空行后为正文；不要加 DKIM-Signature（伪造者没有私钥）
const fs = require('fs');
const { authenticate } = require('mailauth');

(async () => {
  const raw = fs.readFileSync('spoof.eml');
  const cases = [
    // A: 信封域为攻击者未声明 SPF 的域（SPF=none）
    { label: 'A envelope attacker-relay.test', sender: 'bounce@attacker-relay.test', ip: '203.0.113.9' },
    // B: 信封也冒充目标域（SPF=fail，但 DMARC 仍 none）
    { label: 'B envelope spoofed@target', sender: 'spoofed@bitbaby.com', ip: '203.0.113.9' },
    // C: 信封域用真实发布 SPF 白名单内 IP（模拟攻击者自控域，SPF=pass）——这是真实攻击形态
    { label: 'C envelope SPF-pass domain', sender: 'bounce@guerrillamail.com', ip: '168.119.142.36' },
  ];
  for (const c of cases) {
    const r = await authenticate(raw, {
      ip: c.ip, helo: 'relay.attacker', sender: c.sender, mta: 'relay.attacker', trustReceived: false
    });
    console.log('=== ' + c.label);
    console.log('spf   :', JSON.stringify(r.spf && r.spf.status));
    console.log('dkim  :', JSON.stringify((r.dkim && r.dkim.results || []).map(x => x.status)));
    console.log('dmarc :', JSON.stringify(r.dmarc && { status: r.dmarc.status, domain: r.dmarc.domain }));
  }
  // 判读：dmarc.status.result === 'none' 且 dmarc.domain 为目标 From 域
  //   => 收件方无任何 p=reject/quarantine 策略，伪造信不会因 DMARC 被拒。
  // 证伪：若 _dmarc.<目标域> 出现 v=DMARC1;p=reject 且对齐，则结论不成立。
})();