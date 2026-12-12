i45140 探测矩阵（curl --noproxy '*' --path-as-is -A $ARTEX_UA，/api 间隔 12s，单发不重试）：
1) GET /api/admin/withdraws?page=1&limit=5&search=x.html -> 401 / 0B / sha256 e3b0c442...
2) GET /api/admin/users?page=1&limit=5&search=0x1111111111111111111111111111111111111111.html -> 401 / 0B
3) GET /api/config/system -> 200 / 942B action=application/json（阳性对照）
4) GET /api/admin/zzqq9x7?page=1&limit=5&search=.html -> 401 / 0B（阴性对照）
5) GET /api/admin/withdraws?page=1&limit=5&search=x%2Ehtml -> 401 / 0B（编码变体）
响应头与基线 i45116/h_users_json.txt（401-len0，x-content-type-options/x-xss-protection/cache-control/x-frame-options + vary 三行）除 date 外完全一致。
bundle 真实参数：Reconciliation-DG_djhmW.js `k.get(`/admin/withdraws?page=${$.value}&limit=${C.value}`)`；Users-DDSm_KF7.js `G.get("/admin/users",{params:{page,limit,search}})`。