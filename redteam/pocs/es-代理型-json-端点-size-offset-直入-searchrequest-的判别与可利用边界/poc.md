## 判据
1) 默认空体记录基线条数/字节；`{"size":1}` → 1 条；`{"size":10000}` → 10000 条/十几 MB 且 total 不变 ⇒ size 直入 ES。
2) `{"size":50000}` 或 `{"size":1,"offset":100000}` → 返回 `[query_phase_execution_exception] Result window is too large ... [10000]`，且 body 里带 `path=/<index>/all/_search`、`query:{size,from}`、完整 `body`（must/must_not/sort/_source）⇒ offset 直入 from 且索引结构泄露。
3) `{"size":1,"offset":9999}` 返回的记录与 `offset=0` 首条不同 ⇒ from 真实生效（窗口内任意翻页）。
4) 顶层键是否被消费的差分法：`aggs`(cardinality)、`script_fields`({"source":"'x'"})、`search_after`(N 元组)、`query`(match_none)、`sort`(desc) 逐个加进 body，若响应与 `{"size":1}` 基线逐字节同长同内容 ⇒ 该键被忽略，不能注入任意 DSL / 不能绕过 max_result_window。
5) 过滤字段探针：对可疑键传对象 `{"$ne":x}` 或字符串 `"1 OR 1=1"`。若错误为 `[parsing_exception] [term] query does not support [$ne]` 或 `query_shard_exception` 回显 `{"term":{"field":{"value":...}}}` ⇒ 值是 JSON 级插入 term.value，无法逃逸出该层（不是字符串拼接，无 DSL 注入）。

## 升级路径与边界
- 可切子集枚举：若过滤字段被消费（如 sportId），用其把索引切成 <10000 的子集可整段导出；大子集仍受 max_result_window 限制。
- 不可达 ES 直连时（9200/9300 超时）不存在旁路。
- 若顶层 `query`/`aggs`/`script_fields` 被消费（响应出现 aggregations/fields/首条变化）则升级为任意 DSL 注入面，需立即按 ES 脚本/聚合利用链继续。
- 纯公开数据索引 ⇒ 影响上限为批量导出 + 内部结构泄露；见到 PII 字段才升级定级。

## 命令示例
curl -sS --noproxy '*' --resolve host:443:ORIGIN_IP -A "$UA" -H 'Host: host' -H 'Content-Type: application/json' -H 'X-Requested-With: XMLHttpRequest' --data-binary '{"size":1,"offset":9999}' https://host/path
（经记录代理可复测小体量请求；大响应走直连源站，注意 CF 对 POST JSON 可能 403 需 --resolve 绕 CF）