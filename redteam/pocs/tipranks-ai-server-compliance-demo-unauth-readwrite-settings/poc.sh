## 原始验证记录（2026-11-09，ARTEX 验证机 Linux，curl + python 四态鉴权矩阵，工作目录 /opt/artex/data/tasks/18/i4728）

B=https://ai-server.tipranks.com
S=compliance-demo            # slug
TENANT=103                   # 服务端内部租户 id（"Compliance demo"），slug 入口无需知道它

### 证据 1 —— 匿名 GET 读取完整合规配置
$ curl -s $B/api/compliance-demo/$S
200 {
  "name": "Compliance agent demo",
  "settings": {"mode": "...", "regimes": ["ciro","ciro_oeo"], ...},
  "packs": [ ... 7 个监管包 ... ],
  "log_window_minutes": 15
}
packs 覆盖 FINRA / SEC / MiFID II / MAR / CySEC / CIRO / CIRO-OEO。

$ curl -s $B/api/compliance-demo/$S/log
200 {"rows": [], "settings": {...}, "selected_regimes": [...] }

### 证据 2 —— 无鉴权写口：匿名修改监管制度集
$ curl -s -X PUT $B/api/compliance-demo/$S/settings \
    -H 'Content-Type: application/json' \
    -d '{"mode":"<原 mode>","regimes":["ciro"]}'
200 {"ok": true, "settings": {"mode":"<原 mode>","regimes":["ciro"], ...}, "selected_regimes":["ciro"]}

### 证据 3 —— 写后读回，确证持久落库（非仅回显）
$ curl -s $B/api/compliance-demo/$S
200 settings.regimes == ["ciro"]     # 原为 ["ciro","ciro_oeo"]

### 证据 4 —— 复原原配置（取证后必做，避免影响业务）
$ curl -s -X PUT $B/api/compliance-demo/$S/settings \
    -H 'Content-Type: application/json' \
    -d '{"mode":"<原 mode>","regimes":["ciro","ciro_oeo"],
         "ai_disclosure_shown_by_ui":false,"cfd_loss_pct":3.5,
         "cfd_warning_every_answer":false,"oeo_notice_every_answer":false}'
200 {"ok": true, "selected_regimes": ["ciro","ciro_oeo"]}
# GET 读回确认一致

### 证据 5 —— 阳性对照：正式 admin 面鉴权有效
$ curl -s -o /dev/null -w '%{http_code}\n' $B/api/admin/compliance/tenants
401   # {"detail":"Admin authentication required"}
⇒ demo 端点组是**漏挂鉴权**，不是统一拦截层失效。

### 影响与边界（如实）
- 可读写的是 demo 租户（tenant 103「Compliance demo」）的受监管配置，不是正式客户租户；
  但该服务本身面向受监管金融机构，demo 配置被改会静默移除给客户展示的合规提示。
- 未越权读到其他租户：写口按 slug 寻址，未测试 slug 枚举是否可跨租户；不要假设可写生产租户。
- 判为 broken-access-control（写侧 unauthorized），high。
- 修复建议：/api/compliance-demo/* 也挂 admin/service-token 或专用 demo 只读门；
  或 demo 租户配置改为按会话隔离、不可全局持久化。