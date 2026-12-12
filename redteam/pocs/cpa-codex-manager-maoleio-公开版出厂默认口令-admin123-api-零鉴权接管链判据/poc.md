公开仓库 github.com/Maoleio/CPA-Codex-Manager（v1.0.0~v1.1.1，HEAD=v1.1.0-5-g6f8fb5f）审计事实：

【出厂默认值（settings.py SettingDefinition+dataclass 双处一致）】
- webui_access_password 默认 "admin123"（settings.py:93）
- webui_secret_key 默认 "your-secret-key-change-in-production"（settings.py:88/635）
- env 覆盖链：WEBUI_ACCESS_PASSWORD / WEBUI_SECRET_KEY

【公开版 /api/* 九个路由组全部无鉴权】（routes/ 无任何 Depends/auth，_is_authenticated 仅护 HTML 页）
- GET /api/settings → 匿名回全量配置（敏感字段仅 has_access_password 布尔）
- GET /api/accounts → 匿名账号列表；GET /api/accounts/{id}/tokens → 匿名回 access_token/refresh_token/id_token 明文（Codex 账号池凭据）
- POST /api/settings/webui body {"access_password":"新口令"} → 匿名改访问密码（无需旧口令=接管原语）
- WebSocket /api/ws/task/{uuid} 无鉴权直接 accept，但 task_uuid=uuid4() 高熵不可猜，不可利用

【登录机制】POST /login Form(password) vs webui_access_password 常量时间比较（secrets.compare_digest）；错口令 401『密码错误』；成功 302+Set-Cookie webui_auth=HMAC-SHA256(secret_key,password)（httponly,samesite=lax）→ secret_key 默认时知口令即可离线算 cookie，但伪造 cookie 需口令本体，secret 泄露不构成独立绕过。
框架注意：项目是 FastAPI/Starlette+Jinja2（非 Flask）。CORS 为全局 allow_origins=["*"]+allow_credentials=True（登录响应反射任意 Origin）。