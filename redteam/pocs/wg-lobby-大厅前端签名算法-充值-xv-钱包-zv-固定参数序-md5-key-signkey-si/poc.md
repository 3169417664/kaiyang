来源：/opt/artex/data/tasks/231/i7691/flow_20261110-083344/events_A_submitted.json（uuyl10.com 页面 bundle 的本地落盘副本，非访问该主机所得）。

充值签名（bundle 符号 Xv）：
Xv = ({payload:e, signKey:t, siteCode:n}) => {
  let r = ['amount','nonceStr','siteCode','source','tid','time','token','type','userId','version']
      .map(k => e[k] ? `${k}=${e[k]}` : '').filter(Boolean).join('&')
      + '&key=' + (['503','126','128'].includes(n) ? 'fc361cdb770aebc2126cc0dac989c896' : t);
  return md5(r);
}

钱包签名（bundle 符号 Zv）：
Zv = (e,t) => md5(Object.keys(e).sort((a,b)=>a.localeCompare(b)).map(k=>`${k}=${e[k]}`).join('&') + '&key=' + t)

Python 参考实现：
import hashlib
ORDER = ['amount','nonceStr','siteCode','source','tid','time','token','type','userId','version']
def recharge_sign(p, sign_key, site_code):
    base = '&'.join(f'{k}={p[k]}' for k in ORDER if p.get(k))
    key = 'fc361cdb770aebc2126cc0dac989c896' if str(site_code) in {'503','126','128'} else sign_key
    return hashlib.md5((base + '&key=' + key).encode()).hexdigest()
def wallet_sign(p, sign_key):
    base = '&'.join(f'{k}={p[k]}' for k in sorted(p))
    return hashlib.md5((base + '&key=' + sign_key).encode()).hexdigest()

判读口径：
1) 有「payload + sign」成对样例时按上式重算比对；命中只说明生成侧算法一致，仍需服务端接受才算 key 生效。
2) 只有配置里的 sign_key、没有签名样例时（如 u99.com /hall 静态快照池），算法到手也无法验签，不要写成「密钥已验证」。
3) siteCode 503/126/128 的 key 是模板硬编码默认值；同值出现在别的站点服务端配置里，不代表该 key 为目标站专属。