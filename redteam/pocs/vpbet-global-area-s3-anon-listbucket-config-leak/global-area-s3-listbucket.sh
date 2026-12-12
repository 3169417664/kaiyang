#!/usr/bin/env bash
# global-area-s3 匿名 ListBucket / GetObject 只读验证脚本（脱敏）
# 用法：BASE=... CNAME=... bash global-area-s3-listbucket.sh
# 注意 1：执行机有系统代理时必须 --noproxy '*'，否则回显可能来自代理/边缘缓存。
# 注意 2：目标 WAF 会拦非浏览器 UA（默认 curl UA -> 403），UA 要用正常 Chrome。
set -u

BASE="${BASE:-https://global-area-s3.s3.ap-southeast-1.amazonaws.com}"
CNAME="${CNAME:-https://global-s3.<brand>}"
UA="${UA:-Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36}"

echo '== 1) 匿名 ListBucket（直连 AWS 端点，delimiter 模式看顶层前缀）=='
curl -sS --noproxy '*' -A "$UA" -D ./ga_list.hdr -o ./ga_list.xml \
  "$BASE/?list-type=2&delimiter=%2F&max-keys=1000"
grep -iE 'HTTP/|content-type|x-amz-bucket-region' ./ga_list.hdr
grep -o '<Name>[^<]*' ./ga_list.xml | head -1
grep -o '<Prefix>[^<]*' ./ga_list.xml | sed 's/<Prefix>//' | head -50

echo '== 2) 业务 CNAME 入口交叉验证 =='
curl -sS --noproxy '*' -A "$UA" -o /dev/null -w 'HTTP %{http_code} size=%{size_download}\n' \
  "$CNAME/?list-type=2&max-keys=5"

echo '== 3) 配置对象读取（真实 API 域名 / 渠道跳转）=='
for p in app-resource/10.json channelPackage/conf/1000.json; do
  printf '%s -> ' "$p"
  curl -sS --noproxy '*' -A "$UA" -o ./ga_obj -w 'HTTP %{http_code} size=%{size_download}\n' "$BASE/$p"
  head -c 300 ./ga_obj; echo
done

echo '== 4) 白标品牌清单（channelDomain/conf/）=='
curl -sS --noproxy '*' -A "$UA" \
  "$BASE/?list-type=2&prefix=channelDomain/conf/&max-keys=1000" \
  | grep -o '<Key>[^<]*' | sed 's/<Key>//' | head -30

echo '== 5) export/ 前缀：列对象（本案 45,465 个键，需 continuation-token 翻页）=='
curl -sS --noproxy '*' -A "$UA" -o ./ga_export.xml \
  "$CNAME/?list-type=2&prefix=export%2F&delimiter=%2F&max-keys=1000"
grep -o '<KeyCount>[^<]*' ./ga_export.xml
grep -o '<IsTruncated>[^<]*' ./ga_export.xml
grep -o '<Key>[^<]*' ./ga_export.xml | sed 's/<Key>//' | head -20
# 翻页：取 <NextContinuationToken>...</NextContinuationToken>，拼 &continuation-token=<urlencoded> 继续，直到 IsTruncated=false

echo '== 6) 匿名下载一份 export 业务导出并看表头（只抽 1 份定性，不要全量拖）=='
OBJ="${OBJ:-export/%E6%8F%90%E7%8E%B0%E5%AE%A1%E6%89%B9-20260115001821_<rand>.xlsx}"
curl -sS --noproxy '*' -A "$UA" -o ./ga_sample.xlsx -w 'HTTP %{http_code} size=%{size_download} type=%{content_type}\n' \
  "$CNAME/$OBJ"
# xlsx 是 zip，直接看共享字符串即可读出表头与样例值
unzip -p ./ga_sample.xlsx xl/sharedStrings.xml 2>/dev/null | head -c 2000; echo

echo '== 7) 配置对象里的品牌级凭据（client_secret 必须脱敏，勿原样写库/汇报）=='
curl -sS --noproxy '*' -A "$UA" "$CNAME/channelDomain/conf/<brand>.json" \
  | tr ',' '\n' | grep -iE 'googleClient|botId|botName'

echo '== 8) 边界判定：TiDB 备份对象应 403 =='
curl -sS --noproxy '*' -A "$UA" -o ./ga_deny -w 'HTTP %{http_code}\n' \
  "$BASE/backuptidbs/us/snapshot-20261110020002/backupmeta"
head -c 200 ./ga_deny; echo

# 本案实测（2026-11-11，task#84 / finding_id=752 与 759）：
#   ListObjectsV2 delimiter=/ max-keys=1000 -> 200 application/xml, 140+ CommonPrefixes, x-amz-bucket-region: ap-southeast-1
#   app-resource/10.json -> 200 {"api":"https://<real-api-domain>","cdn":"https://global-s3.<brand>"}
#   prefix=export/ -> 45,465 个对象，IsTruncated=true
#   GET /export/提现审批-20260115001821_<rand>.xlsx -> 200 vnd.openxmlformats-... 28,983 字节
#     表头：提现订单号|第三方订单号|玩家id|所属渠道|提现金额|打款方式|审核状态|注册IP|提现IP
#     样例行：...|已打款|<channel>（金额量级 300，单位按业务口径）
#   channelDomain/conf/<brand>.json -> 200，含 googleClientSecret: GOCSPX-<REDACTED>、botId/botName
#   backuptidbs/us/snapshot-20261110020002/backupmeta -> 403 <Code>AccessDenied</Code>
