#!/usr/bin/env python3
# 用法: 把 swagger.json 放在同目录, 修改 H 为目标, 运行即得逐条结果 sweep_unauth.jsonl
import json, subprocess, time, hashlib
d = json.load(open('swagger.json'))
H = 'http://183.178.184.110:3003'      # <-- 目标
BASE = d.get('basePath', '')
out = open('sweep_unauth.jsonl', 'w')
items = [(m.upper(), p) for p, v in sorted(d['paths'].items()) for m in v]
print('total', len(items))
for i, (m, p) in enumerate(items):
    url = H + BASE + p
    cmd = ['curl', '-sS', '--noproxy', '*', '-m', '10', '-o', '/tmp/b',
           '-w', '%{http_code} %{size_download} %{content_type}', '-X', m, url,
           '-H', 'Content-Type: text/plain', '--data-binary', 'x']
    r = subprocess.run(cmd, capture_output=True, text=True)
    try:
        body = open('/tmp/b', 'rb').read()
    except Exception:
        body = b''
    rec = {'i': i, 'm': m, 'path': p, 'meta': r.stdout.strip(),
           'sha': hashlib.sha256(body).hexdigest()[:16], 'len': len(body),
           'body': body.decode('utf-8', 'replace')[:300], 'err': r.stderr.strip()[:100]}
    out.write(json.dumps(rec, ensure_ascii=False) + '\n'); out.flush()
    time.sleep(0.15)
out.close()
print('done')
# 判读: 出现频次最高的 (meta,len,sha) 即鉴权拒绝基线; 任何偏离项 = 候选越权点, 逐条人工复核 detail 文案