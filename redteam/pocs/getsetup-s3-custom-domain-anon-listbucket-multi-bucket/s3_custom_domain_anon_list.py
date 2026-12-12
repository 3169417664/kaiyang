#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
S3 自定义域名前置桶：匿名 ListBucket 判定 + 桶名反查 + 翻页全量枚举 + 对象抽样下载

用法:
  python s3_custom_domain_anon_list.py hosts.txt --out ./s3_enum --max-keys 1000 --all --download 2
  python s3_custom_domain_anon_list.py hosts.txt --no-env        # 本机有 TUN/fake-IP/全局代理时

hosts.txt: 每行一个候选子域（不带 scheme），# 开头为注释。
判据    : HTTP 200 + 体含 <ListBucketResult>（且能解析出 <Name>/<Key>）才算匿名可列举。
依赖    : requests（pip install requests）
"""
import argparse
import os
import re
import sys
import time
import urllib.parse
import xml.etree.ElementTree as ET

import requests

NS = {'s3': 'http://s3.amazonaws.com/doc/2006-03-01/'}
UA = {'User-Agent': ('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                     '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36'),
      'Accept': '*/*'}
# 值得优先下载的“可能是业务数据”的扩展名
INTEREST = ('.csv', '.json', '.xls', '.xlsx', '.txt', '.sql', '.bak', '.zip',
            '.pdf', '.vtt', '.srt', '.log', '.xml')


def new_session(no_env=False):
    s = requests.Session()
    if no_env:
        # 排除 HTTP(S)_PROXY / TUN / fake-IP 污染；走平台代理时不要开
        s.trust_env = False
    s.headers.update(UA)
    return s


def parse_list(xml_bytes):
    root = ET.fromstring(xml_bytes)
    keys = []
    for c in root.findall('s3:Contents', NS):
        keys.append({
            'key': c.findtext('s3:Key', default='', namespaces=NS),
            'size': int(c.findtext('s3:Size', default='0', namespaces=NS) or 0),
            'lm': c.findtext('s3:LastModified', default='', namespaces=NS),
        })
    return root, keys


def probe(s, host, max_keys=5):
    url = 'https://%s/?list-type=2&max-keys=%d' % (host, max_keys)
    info = {'host': host, 'http': 0, 'ctype': '', 'region': '', 'server': '',
            'bucket': '', 'keys': [], 'truncated': False, 'token': '', 'err': ''}
    try:
        r = s.get(url, timeout=30, allow_redirects=False)
    except Exception as e:
        info['err'] = 'EXC %s' % e
        return info
    info['http'] = r.status_code
    info['ctype'] = r.headers.get('Content-Type', '')
    info['region'] = r.headers.get('x-amz-bucket-region', '')
    info['server'] = r.headers.get('Server', '')
    if r.status_code == 200 and b'<ListBucketResult' in r.content:
        try:
            root, keys = parse_list(r.content)
        except ET.ParseError as e:
            info['err'] = 'XMLError %s' % e
            return info
        info['bucket'] = root.findtext('s3:Name', default='', namespaces=NS) or ''
        info['keys'] = keys
        info['truncated'] = (root.findtext('s3:IsTruncated', default='false',
                                           namespaces=NS) or '').lower() == 'true'
        info['token'] = root.findtext('s3:NextContinuationToken', default='',
                                      namespaces=NS) or ''
    else:
        m = re.search(r'<Code>([^<]+)</Code>', r.text or '')
        info['err'] = m.group(1) if m else ('HTTP %s' % r.status_code)
    return info


def list_all(s, host, info, max_keys=1000, hard_limit=0, delay=1.0):
    """按 continuation-token 翻页；hard_limit=0 表示不限条数。"""
    out = list(info['keys'])
    token, truncated, pages = info['token'], info['truncated'], 1
    while truncated and token and (hard_limit == 0 or len(out) < hard_limit):
        q = urllib.parse.urlencode({'list-type': '2', 'max-keys': max_keys,
                                    'continuation-token': token})
        try:
            r = s.get('https://%s/?%s' % (host, q), timeout=60)
            if r.status_code != 200:
                break
            root, keys = parse_list(r.content)
        except Exception:
            break
        out.extend(keys)
        truncated = (root.findtext('s3:IsTruncated', default='false',
                                   namespaces=NS) or '').lower() == 'true'
        token = root.findtext('s3:NextContinuationToken', default='', namespaces=NS) or ''
        pages += 1
        if hard_limit and len(out) >= hard_limit:
            break
        time.sleep(delay)
    return out, pages


def download(s, host, key, out_dir):
    """匿名下载单个对象；key 必须整体 URL 编码（safe='/' 保留路径分隔）。"""
    enc = urllib.parse.quote(key, safe='/')
    local = os.path.join(out_dir, re.sub(r'[^A-Za-z0-9._-]', '_', key)[-120:])
    try:
        r = s.get('https://%s/%s' % (host, enc), timeout=120, stream=True)
    except Exception as e:
        return None, 'EXC %s' % e
    if r.status_code != 200:
        return None, 'HTTP %s' % r.status_code
    n = 0
    with open(local, 'wb') as f:
        for chunk in r.iter_content(65536):
            f.write(chunk)
            n += len(chunk)
            if n > 50 * 1024 * 1024:   # 单对象超过 50MB 只留前 50MB，避免拉爆
                break
    return local, '%d bytes ctype=%s' % (n, r.headers.get('Content-Type', ''))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('hosts_file')
    ap.add_argument('--out', default='./s3_enum')
    ap.add_argument('--max-keys', type=int, default=1000)
    ap.add_argument('--all', action='store_true', help='翻页拉全量 key（默认只看第一页）')
    ap.add_argument('--limit', type=int, default=0, help='配合 --all 的最多 key 数，0=不限')
    ap.add_argument('--download', type=int, default=1, help='每个可列举桶下载几个对象，0=不下载')
    ap.add_argument('--delay', type=float, default=1.0, help='翻页间隔秒（别打太猛）')
    ap.add_argument('--no-env', action='store_true', help='忽略系统代理环境变量（TUN/fake-IP 场景）')
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    s = new_session(args.no_env)

    with open(args.hosts_file, encoding='utf-8') as f:
        hosts = [ln.strip() for ln in f
                 if ln.strip() and not ln.strip().startswith('#')]

    summary = []
    for host in hosts:
        print('=== %s' % host)
        info = probe(s, host, max_keys=min(args.max_keys, 1000) if args.all else 5)
        if info['http'] == 200 and info['bucket']:
            print('  [+] ANON LIST OK  bucket=%s  region=%s  server=%s'
                  % (info['bucket'], info['region'] or '?', info['server'] or '?'))
            keys = info['keys']
            if args.all:
                keys, pages = list_all(s, host, info, max_keys=args.max_keys,
                                       hard_limit=args.limit, delay=args.delay)
                print('  [*] pages=%d keys=%d' % (pages, len(keys)))

            kf = os.path.join(args.out, host.replace('/', '_') + '.keys.tsv')
            with open(kf, 'w', encoding='utf-8') as fo:
                for k in keys:
                    fo.write('%s\t%d\t%s\n' % (k['key'], k['size'], k['lm']))
            print('  [*] keys -> %s' % kf)

            # 扩展名分布 + 关键词狩猎
            ext = {}
            for k in keys:
                e = os.path.splitext(k['key'])[1].lower() or '(none)'
                ext[e] = ext.get(e, 0) + 1
            print('  [*] ext: %s' % ', '.join('%s=%d' % (a, b) for a, b in
                                              sorted(ext.items(), key=lambda x: -x[1])[:12]))
            hits = [k for k in keys
                    if any(kw in k['key'].lower() for kw in
                           ('export', 'transcript', 'participant', 'attend', 'roster',
                            'user', 'customer', 'invoice', 'backup', 'notes/', 'report'))]
            for k in hits[:10]:
                print('      kw-hit: %s (%d)' % (k['key'], k['size']))

            # 抽样下载：优先业务数据类扩展名，其次第一个 key
            if args.download > 0:
                cand = [k for k in keys
                        if os.path.splitext(k['key'])[1].lower() in INTEREST]
                if not cand:
                    cand = keys
                for k in cand[:args.download]:
                    path, msg = download(s, host, k['key'], args.out)
                    print('      GET %s -> %s' % (k['key'][:100], msg))
                    if path:
                        print('          saved %s' % path)
                    time.sleep(args.delay)

            summary.append((host, info['bucket'], info['region'], len(keys), 'LISTABLE'))
        else:
            print('  [-] not listable: HTTP %s %s (ctype=%s)'
                  % (info['http'], info['err'], info['ctype']))
            summary.append((host, '', info['region'], 0, info['err']))

    sf = os.path.join(args.out, 'summary.tsv')
    with open(sf, 'w', encoding='utf-8') as f:
        f.write('host\tbucket\tregion\tkeys\tverdict\n')
        for row in summary:
            f.write('\t'.join(str(x) for x in row) + '\n')
    print('\n[*] summary -> %s' % sf)
    print('[*] 记住做阴性对照：同族配置正确的兄弟子域 /?list-type=2 应为 403 AccessDenied，')
    print('    并用 https://<bucket>.s3.<region>.amazonaws.com/?list-type=2 交叉验证，排除 CDN 伪造 200。')


if __name__ == '__main__':
    sys.exit(main())

# ---------------------------------------------------------------------------
# 实测变体记录（同一脚本直接复用于两套环境，2026-11-07 task#32）
#
# A) 生产：*.getsetup.io —— 自定义域直连 S3（无 CF 拦截 200 的问题）
#    content-assets.getsetup.io      -> gsu-content-api-production
#    session-assets.getsetup.io      -> gsu-session-assets-production-us-east-1
#    partner-assets.getsetup.io      -> gsu-partner-api-production
#    gsu-vods-assets.getsetup.io     -> gsu-vods-production
#    阴性对照 recordings/assets.getsetup.io -> 403 AccessDenied
#
# B) 开发：*.gsudevelopment.com —— CloudFront(OAI) 回源，仍然全量可列
#    partner-assets.gsudevelopment.com  -> gsu-partner-api-development  (386 key, IsTruncated=false)
#    gsu-vods-assets.gsudevelopment.com -> gsu-vods-development         (770 key; vtt 116/srt 115/json 106)
#    content-assets.gsudevelopment.com  -> gsu-content-api-development  (503 key; csv 15/pdf 13)
#    匿名 GetObject 命中运营 CSV：data_unique_class_with_replay_video_*.csv
#      字段含 primaryGuideName 与 zoomMeetingId/zoomMeetingPassword/zoomMeetingJoinUrl
#    关键判据：CF 前置时直连 <bucket>.s3.<region>.amazonaws.com 会 403 AccessDenied，
#              该 403 不代表“不可列举”，要以 <ListBucketResult> 原生 XML + Via: cloudfront.net
#              + X-Amz-Bucket-Region + 对象无签名 200 定真。
# ---------------------------------------------------------------------------