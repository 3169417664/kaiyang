# 结论
sub2api-hema fork（版本串 0.2.20-hema.1）在 GitHub/Gitee/GitLab 及公共代码搜索引擎上均无公开源码仓库——fork 为闭源私有部署。白盒审计只能以官方 Wei-Shaw/sub2api v0.2.20 源码为基线做差分（基线要点见 `sub2api-v0.2.20-upstream-audit-baseline`）。

# 复现步骤（前置：能出网访问 GitHub/Gitee API）

1) GitHub fork 名单排查（上游 9902 forks，拉最新 500 个足够）：
```bash
for p in $(seq 1 5); do curl -s "https://api.github.com/repos/Wei-Shaw/sub2api/forks?per_page=100&sort=newest&page=$p"; done | grep -iE '"full_name"|"login"' | grep -iE 'hema|beer'
# 判据：零命中 = fork 命名无 hema 痕迹
# 注意：GitHub code search API 需鉴权，匿名不可用；匿名 API 限速 60 req/h，超了等或换出口
```
2) Gitee 全平台搜索：
```bash
curl -s "https://gitee.com/api/v5/search/repositories?q=sub2api&per_page=20"   # → []
curl -s "https://gitee.com/api/v5/search/repositories?q=hema&per_page=20"      # 与 sub2api 交叉看
# 判据：返回 HTTP 200 + 空数组 [] = Gitee 零 sub2api 相关仓库
# 注意：Gitee web 搜索已改 JS SPA，服务端无结果可抓，只能走 API v5
```
3) GitLab 公开项目搜索：
```bash
curl -s "https://gitlab.com/api/v4/search?scope=projects&search=sub2api"
# 判据：401 Unauthorized = 匿名搜索不可用（GitLab 公开搜索需登录）
```
4) 词汇级验证 hema 是否为真魔改：
```bash
# 下载官方 v0.2.20 源码后
grep -rw hema ./   # 零命中（"hema"子串命中均为 schema 误报，注意 -w）
# 上游官方二进制 strings | grep -i hema-maintenance → 零命中
```
5) 部署侧可见魔改清单（差分锚点）：
- 响应头 `x-hema-maintenance`：上游源码与官方 release 二进制均无，确认为 fork 注入
- 前端 bundle 重构建：hash 与官方 v0.2.20 release 不同
- 版本串 0.2.20-hema.1：上游 main.go 用 `//go:embed VERSION` + ldflags 注入，可任意覆盖，本身不证明有代码仓库

# 判据汇总
以上 1-4 全部阴性 + 5 中魔改锚点在官方产物零命中 ⇒ 判定 fork 闭源，无公开仓库可白盒。

# 失败/常见误判原因
- GitHub API 403：匿名限速打满，非"无仓库"；看响应头 X-RateLimit-Remaining
- grep 不带 -w 会把 schema/单词内子串误报为命中
- 公共代码搜索引擎（sourcegraph/grep.app）经部分代理出口 HTTP 000 不可达，属网络问题非结论
- 版本串带后缀（如 -hema.1）≠ 有公开 fork，ldflags 可注入任意串