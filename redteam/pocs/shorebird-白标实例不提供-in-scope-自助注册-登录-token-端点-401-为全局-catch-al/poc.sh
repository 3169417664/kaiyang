# 判伪流程（约 12 请求）
BASE=https://slot.yongli88.co   # --noproxy '*' -k
for p in /api/v1/users /api/v1/auth /api/v1/login /api/v1/token /api/v1/zzz-random-ctrl; do
  for m in GET OPTIONS; do
    curl --noproxy '*' -k -s -X $m -o /tmp/b -w "$m $p %{http_code} %{size_download} " "$BASE$p"
    md5sum /tmp/b
    sleep 0.6
  done
done
# 预期：候选路径与随机对照全部 401/160B 且 md5 相同 => 端点不存在（catch-all）
# 对照：GET /api/v1/users/me 无凭据 -> 404 160B user_get_user_not_found（唯一真实路由）

## 判据
- 候选路径与随机路径 md5 相同 => 该路径不存在，401 无区分度
- 出现 2xx / 非 catch-all 业务码 / 表单语义 => 存在自助入口，结论推翻
## 证伪的负向价值
后续 worker 不要再花预算在 /auth、/login、/register、/token、magic-link、password/reset、sb_api_ 猜测上。
