# 结论（2026-11-10 task#189 实测）
1) /api/v2/domains?country= 走参数化查询，未证实注入：
   - cn'&&1=1# 与 cn'&&1=2#（MySQL &&=AND，可过 WAF）响应完全一致（都是默认域 zportal.pro），无布尔分叉。
   - cn' / cn'' 无 500/语法错；% 不命中、%00 不截断、cnx 不前缀匹配。
   - 时间盲不可用：SLEEP(3)/SLEEP(6) 被 Akamai 403；S\LEEP(8) 仍 403（边缘先剥离反斜杠再判 WAF）。
2) /api/v2/blacklist 的 skipId 没有任何校验查询：def、doesnotexist、<UUID>'、<UUID>'&&1=1#、<UUID>'&&1=2# 全部 200 且被 GET 按 userId 原样回读。
   → 旧条目"非法 skipId 回读为空、判据必须是写后回读一致"不成立，空回读是写入/读取时序抖动。
3) 403 属性：text/html "Access Denied"+Reference #18.xxx+errors.edgesuite.net+akamai-cache-status、无应用 CORS 头 = Akamai 边缘。
   - 内容型 WAF：冷却 70s 单发 cn' OR 1=1-- - → 403，紧接良性 cn → 200。
   - 另一层：直连出口连续探测后良性请求也全 403（换代理出口立即恢复 200）= IP 级速率控制/临时封禁。
4) JSON body 侧边缘过滤更松：userId/skipId 中的 ' && # (SELECT 1) 均可过并原样入库；SUBSTR(...) 被 403。

# 复现要点
curl -sS --http1.1 (走平台代理) \
  'https://red.texexp.com/api/v2/domains?country=cn%27%26%261%3D1%23&userId=1'
  # 200 {"name":"zportal.pro",...}
  'https://red.texexp.com/api/v2/domains?country=cn%27%26%261%3D2%23&userId=1'
  # 200 同上（无分叉）
curl -sS -X POST 'https://red.texexp.com/api/v2/blacklist' -H 'Content-Type: application/json' \
  -d '{"userId":"t1","skipId":"def"}'; curl -sS 'https://red.texexp.com/api/v2/blacklist?userId=t1'
  # {"message":"added to blacklist"} / {"blacklist":["def"]}

# 注意
- 直连出口可能已被 Akamai 临时封（良性也 403），必须走平台代理，并做"恶意 403 + 立即良性 200"对照区分内容 WAF 与 IP 封。
- 401/403 不能当"接口不存在"；/api/v2 两个接口零鉴权这一既有条目仍成立。