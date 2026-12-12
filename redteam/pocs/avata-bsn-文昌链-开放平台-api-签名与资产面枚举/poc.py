# AVATA OpenAPI（https://apis.avata.bianjie.ai）签名与枚举

## 签名（实测有效）
ts = str(int(time.time()*1000))  # 毫秒
signstr = json.dumps({"path_url": path, **{"query_"+k: v for k,v in query.items()},
                      **{"body_"+k: v for k,v in body.items()}},
                     separators=(',',':'), sort_keys=True, ensure_ascii=False)
X-Signature = sha256((signstr + ts + API_SECRET).encode()).hexdigest()
头：X-Api-Key / X-Timestamp / X-Signature，Content-Type: application/json

要点：
- path_url 用完整路径（路径参数如 {class_id}/{account}/{mt_id} 直接拼进 path_url，实测 200）
- query 值统一转 str 再参与签名
- 请求 URL 的 query 用 urlencode 原样发送
- TLS 偶发 SSLEOFError：重试 1-3 次（间隔 4s）即恢复，不是封禁

## 凭据有效性验证（只读，1 次请求）
GET /v1beta1/accounts?account=<ADMIN>&limit=10
200 且 accounts[0].name 与业务品牌对应 => 实锤

## 资产面枚举（全部只读）
GET /v1beta1/accounts?limit=50&offset=N            -> 全量链账户 total_count
GET /v1beta1/nft/classes[?owner=]&limit=50         -> NFT 类别
GET /v1beta1/nft/nfts[?owner=]&limit=50            -> NFT 实例（name/uri/data/owner/tx_hash）
GET /v1beta1/nft/nfts/{class_id}/{nft_id}          -> 单枚明细
GET /v1beta1/mt/classes?limit=50&offset=N          -> MT 类别（可翻完全量）
GET /v1beta1/mt/mts?class_id=...&limit=50          -> MT 发行（issue_data.count / mt_count / mint_times）
GET /v1beta1/mt/mts/{class_id}/{account}/balances  -> 指定账户 MT 余额（account 放路径，放 query 会报 invalid account format）

## 权限判别口径
- 403 {"code":"FORBIDDEN","message":"The project does not have permission..."} => 项目未开通该接口（如 /v1beta1/orders）
- 501 NOT_IMPLEMENTED（/v1beta1/tx/queue/info）=> 平台侧未开放
- 400 "xxx is a required field"（写接口空 body）=> 签名与路由鉴权已通过、进入参数校验；写路由对项目已开通，但尚未证明具体操作被允许
- /v1beta1/accounts/history、/v1beta1/mt/.../history 常 500 INTERNAL_ERROR
- /v1beta1/tx/{operation_id} 只能查铸造/转移类 operation，创建链账户的 operation_id 会 404

## 写接口（未实测，空体探针判开通）
POST /v1beta1/account；/v1beta1/mt/mt-issues/{class_id}；/v1beta1/mt/mt-mints/{class_id}/{mt_id}；
/v1beta1/mt/mt-transfers/{class_id}/{owner}/{mt_id}；/v1beta1/mt/class-transfers/{class_id}/{owner}；
/v1beta1/nft/nfts/{class_id}/{owner}（铸造）；/v1beta1/nft/batch/...；/v1beta1/nft/class-transfers/...
托管模式下项目 Key 可替账户签名，拿到 Key 等价于控制项目内链上资产的潜在铸造/转移能力。