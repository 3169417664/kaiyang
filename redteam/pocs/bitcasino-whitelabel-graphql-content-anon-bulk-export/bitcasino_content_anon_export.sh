# bitcasino 白标 GraphQL content 匿名全量导出

## 0. 环境
- 直连，必须 `curl --noproxy '*'`
- 必须带 `Origin: https://<host>`（否则 content 返回空 edges）
- 串行，间隔 >= 2s（并行 -> 500 裸 {}）

## 1. 匿名可读 + 规模判定
```bash
HOST=bitcasino9.io
curl --noproxy '*' -s -X POST "https://$HOST/graphql" \
  -H 'Content-Type: application/json' \
  -H "Origin: https://$HOST" \
  --data '{"query":"query{content{pages(first:2,filter:{site:\"bitcasino\"}){totalCount edges{node{title handle}}}}}"}'
# 200 {"data":{"content":{"pages":{"totalCount":16569,"edges":[{"node":{"title":"Weekly Wager Races","handle":"2025-09-weekly-wager-races"}}]}}}}
```

## 2. 跨品牌横推（同一后端）
```bash
# site 换成 sportsbet
--data '{"query":"query{content{pages(first:2,filter:{site:\"sportsbet\"}){totalCount edges{node{title handle}}}}}"}'
# -> totalCount 30105
```

## 3. 按 section 拉整段正文（单请求可达数 MB）
```bash
curl --noproxy '*' -s -X POST "https://$HOST/graphql" \
  -H 'Content-Type: application/json' -H "Origin: https://$HOST" \
  --data '{"query":"query{content{pages(first:100,filter:{site:\"sportsbet\",section:\"promotions-main\"}){edges{node{title handle mainBlock terms publishEndDate}}}}}"}' \
  -o promo_$(date +%s).json
# 单次回 4097599 字节；mainBlock=完整富文本 HTML（<div class="wsr-page">… data-action="opt-in"）
# terms=完整 T&C <ol><li>…；section 枚举：bitcasino promotions-main=53 / sportsbet=102
```

## 4. 服务端全文检索（单 token）
```bash
--data '{"query":"query{content{pages(first:5,filter:{site:\"sportsbet\",search:\"bonus\"}){totalCount edges{node{title}}}}}'
# -> totalCount 3532
```

## 5. 全量翻页
```graphql
query {
  content {
    pages(first: 100, filter: {site: "bitcasino"}) {
      pageInfo { endCursor hasNextPage }
      edges { node { title handle sectionHandle mainBlock terms publishEndDate } }
    }
  }
}
```
带 `after: "<endCursor>"` 串行翻，2s 间隔。

## 判据
- 成功：200 且 `data.content.pages.edges` 非空、totalCount 与站点实际页数量级相符。
- 失败：空 edges -> 检查 Origin；500 空体 -> 降并发/降 first；TLS EOF -> 去掉代理。

## 备注
PowerShell / 内网脚本注意不要把这些请求包装成变量后再拆（body 中的引号转义易出错），直接 heredoc 写 body 文件最稳。
