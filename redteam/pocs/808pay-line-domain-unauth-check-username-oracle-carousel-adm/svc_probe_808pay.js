// 808Pay / 988Pay 系 /svc 加密客户端（Node 18+，仅用 WebCrypto）
// 用法：HOST=https://<线路域> node svc_probe_808pay.js GET '/api/v1/mms/home/check_username?username=qingning'
const { webcrypto } = require('crypto');
const crypto = webcrypto;

const HOST = process.env.HOST || 'https://<线路域名>';
// 两个 HKDF label：前端 bundle 中是十六进制串 XOR 0x5A。换站必须从 main.js 重新提取，勿盲抄。
const HEX_AES  = process.env.HEX_AES  || '3f343928232a2e33353477313f2329772c69773b3f29';
const HEX_SIGN = process.env.HEX_SIGN || '3f343928232a2e33353477313f2329772c697732373b39';

const decHex = h => {
  const o = [];
  for (let i = 0; i < h.length; i += 2) o.push(parseInt(h.slice(i, i + 2), 16) ^ 90);
  return Buffer.from(o).toString('utf8');
};
const AES_LABEL = decHex(HEX_AES), SIGN_LABEL = decHex(HEX_SIGN);

const b64  = b => Buffer.from(b).toString('base64');
const toU  = s => s.replace(/\+/g, '-').replace(/\//g, '_').replace(/=/g, '');
const fromU = s => { let n = s.replace(/-/g, '+').replace(/_/g, '/'); while (n.length % 4) n += '='; return Buffer.from(n, 'base64'); };

let PUB = null, SESS = null;

// 1) 服务器公钥：GET /key/v3/get -> base64(JSON JWK: {"kty":"EC","crv":"P-256","x","y","alg":"ES256"})
async function getServerPub() {
  if (PUB) return PUB;
  const r = await fetch(HOST + '/key/v3/get', { headers: { 'User-Agent': process.env.ARTEX_UA || 'curl/8' } });
  const t = (await r.text()).trim();
  PUB = JSON.parse(Buffer.from(t, 'base64').toString('utf8'));
  return PUB;
}

// 2) ECDH P-256 -> HKDF-SHA256 两路 label -> AES-256-GCM + HMAC-SHA256
async function hkdf(ikm, label, algo, usages) {
  const salt = new Uint8Array(32);
  const sk = await crypto.subtle.importKey('raw', salt, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const prk = await crypto.subtle.sign('HMAC', sk, ikm);
  const pk = await crypto.subtle.importKey('raw', prk, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const info = new Uint8Array(label.length + 1);
  info.set(label, 0); info[label.length] = 1;
  const okm = await crypto.subtle.sign('HMAC', pk, info);
  return crypto.subtle.importKey('raw', okm, algo, false, usages);
}

async function makeSession() {
  if (SESS) return SESS;
  const sj = await getServerPub();
  const kp = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveKey', 'deriveBits']);
  const sk = await crypto.subtle.importKey('jwk', sj, { name: 'ECDH', namedCurve: 'P-256' }, true, []);
  const sh = await crypto.subtle.deriveBits({ name: 'ECDH', public: sk }, kp.privateKey, 256);
  const aes = await hkdf(sh, new TextEncoder().encode(AES_LABEL),  { name: 'AES-GCM', length: 256 }, ['encrypt', 'decrypt']);
  const hm  = await hkdf(sh, new TextEncoder().encode(SIGN_LABEL), { name: 'HMAC', hash: 'SHA-256' }, ['sign']);
  const pj  = await crypto.subtle.exportKey('jwk', kp.publicKey);
  SESS = { aes, hm, pub: Buffer.from(JSON.stringify(pj)).toString('base64') };
  return SESS;
}

async function enc(s, p, iv) {
  iv = iv || crypto.getRandomValues(new Uint8Array(12));
  const ct = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, tagLength: 128 }, s.aes, new TextEncoder().encode(p));
  return { ct: b64(ct), ivB64: b64(iv), iv };
}

// 3) 请求
//    URL       = /svc/<base64url(GCM(明文 path))>
//    头        = X-Key=客户端公钥JWK(base64url)、X-Sign=path 的 GCM IV(base64url)、
//                X-Encrypt-Ver=3、X-Encrypt-Timestamp=<ms>、
//                X-Encrypt-Signature=base64url(HMAC("<signedPart>|<ts>|<iv_b64>"))
//                signedPart = GET/DELETE 时为明文 path，POST/PUT 时为明文 body
//    POST body = base64(GCM(body))，响应体 base64(GCM)，解密 IV 在响应头 x-sign
async function call(method, path, body, opts = {}) {
  const s = await makeSession();
  const ts = Date.now().toString();
  const e = await enc(s, path);
  const h = {
    'X-Key': toU(s.pub),
    'X-Sign': toU(e.ivB64),
    'X-Encrypt-Ver': '3',
    'X-Encrypt-Timestamp': ts
  };
  let data = '', payload;
  if (body !== undefined && body !== null && method !== 'GET' && method !== 'DELETE') {
    data = typeof body === 'string' ? body : JSON.stringify(body);
    payload = (await enc(s, data, e.iv)).ct;
  }
  const signed = (method === 'GET' || method === 'DELETE' || body == null) ? path : data;
  const sig = await crypto.subtle.sign('HMAC', s.hm, new TextEncoder().encode(`${signed}|${ts}|${e.ivB64}`));
  h['X-Encrypt-Signature'] = toU(b64(sig));
  if (opts.token) h['Authorization'] = opts.token;          // 本组两个接口不需要
  if (opts.extraHeaders) Object.assign(h, opts.extraHeaders);

  const url = HOST + '/svc/' + toU(e.ct) + (opts.query ? '?' + opts.query : '');
  const r = await fetch(url, { method, headers: h, body: payload });
  const text = await r.text();
  const rs = r.headers.get('x-sign');
  let decoded = null;
  if (rs) {
    try {
      decoded = Buffer.from(await crypto.subtle.decrypt(
        { name: 'AES-GCM', iv: fromU(rs), tagLength: 128 }, s.aes, Buffer.from(text, 'base64')
      )).toString('utf8');
    } catch (_) { /* 非加密响应 */ }
  }
  return { status: r.status, decoded, raw: decoded ? undefined : text.slice(0, 300) };
}

module.exports = { call };

if (require.main === module) {
  const [m, p, b] = process.argv.slice(2);
  call((m || 'GET').toUpperCase(), p, b ? JSON.parse(b) : undefined)
    .then(r => console.log(JSON.stringify(r, null, 2)))
    .catch(e => { console.error(e); process.exit(1); });
}