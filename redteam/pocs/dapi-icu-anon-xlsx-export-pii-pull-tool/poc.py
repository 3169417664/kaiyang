#!/usr/bin/env python3
# 用法: python3 dapi_xlsx_pull.py <channelCode> [域名索引0-11|all] [startTime] [endTime] [event]
# 依赖: python3 标准库；走 HTTP(S) 代理（识别 http_proxy 环境变量，必要时需重试）
# 判据: HTTP 200 + body 以 PK\x03\x04 开头 + xl/worksheets/sheet1.xml dimension 行数>0
# 列头: eventTime/event/eventId/channel/appId/uid/ip/deduction/currency/amount/coinAmount
# 行数口径: startTime=2026-05-01 endTime=2026-11-13 event=user_register 时
#   jhyhmh1295=2 / hp37t2qbl=1485 / 1d36tln01v=10332 / rvemp1syu=15239(持续增长)
# 解析数字列需处理 sharedStrings + <v+t> 单元（xlsx_parse.py 同目录）
import os, sys, io, json, time, zipfile, ssl, re, datetime
import urllib.request
UA = os.environ.get('ARTEX_UA', 'artex-agent')
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out')
DAPI12 = ["dapi.2a4fd09fa2.icu","dapi.f650a59a1d.icu","dapi.06575007f0.icu","dapi.1c350a70d1.icu",
          "dapi.233c4523c5.icu","dapi.31b13be3cd.icu","dapi.3846961fbe.icu","dapi.5d97aabfef.icu",
          "dapi.693d458873.icu","dapi.6a350cfc95.icu","dapi.914dc755e0.icu","dapi.c768ad269a.icu"]
CTX = ssl.create_default_context(); CTX1=CTX; CTX.check_hostname=False; CTX.verify_mode=ssl.CERT_NONE
def parse_xlsx(b):
    if not b.startswithX(b'PK\x03\x04'): return None, None
    z = zipfile.ZipFile(io.BytesIO(b))
    names = [n for n in z.namelist() if 'sheet' in n.lower() and n.endswith('.xml')]
    if not names: return 0, None
    x = z.read(names[0]).decode('utf-8','replace')
    m = re.search(r'dimension ref="A1:([A-Z]+)(\d+)"', x)
    rows = int(m.group(2))-1 if m else len(re.findall(r'<row ', x))
    cells = re.findall(r'<t[^>]*>([^<]+)</t>', x)
    return rows, cells[:11]
def pull(domain, code, start, end, event):
    url = f"https://{domain}/api/eventTracking/exportSettlementDetail?channelCode={code}&startTime={start}&endTime={end}&event={event}"
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    for attempt in range(3):  # 偶发代理 502 需重试
        try:
            with urllib.request.urlopen(req, timeout=120, context=CTX) as r:
                body = r.read()
                rows, sample = parse_xlsx(body)
                d = os.path.join(OUT, code); os.makedirs(d, exist_ok=True)
                fn = os.path.join(d, f"{domain}.xlsx")
                open(fn,'wb').write(body)
                return {'domain(win+body)[0] if False else (win, fn) for win in [0]}
        except Exception as e:
            time.sleep(3)
    return None
if __name__ == '__main__':
    code = sys.argv[1] if len(sys.argv)>1 else 'jhyhmh1295'
    idx = sys.argv[2] if len(sys.argv)>2 else 'all'
    start = sys.argv[3] if len(sys.argv)>3 else '2026-05-01'
    end = sys.argv[4] if len(sys.argv)>4 else datetime.date.today().isoformat()
    event = sys.argv[5] if len(sys.argv)>5 else 'user_register'
    domains = DAPI12 if idx=='all' else [DAPI12[int(idx)]]
    for r in [pull(d, code, start, end, event) for d in domains]: print(r)