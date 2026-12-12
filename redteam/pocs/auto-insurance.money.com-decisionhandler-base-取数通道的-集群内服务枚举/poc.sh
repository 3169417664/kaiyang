结论：base 取数通道只能回填「合法 JSON 对象」、且不暴露上游状态码，因此内部服务枚举只能靠 tree=dict 判定。43 发覆盖：①9 个同集群 handler 服务名根路径与 version/health/config/env/swagger.json；②product/slideTree ../ 后缀穿越（阳性对照已证明可跳出 /slidetrees/）；③Azure IMDS(169.254.169.254、十进制 2852039166、0xA9FEA9FE、userinfo) ；④127.0.0.1 的 15000/15001/8080/3000/9090/80 与 logger:9200/kube-dns。唯一回填 JSON 的是 addressverifier 根（公开环境元数据，无凭据）和 leadhandler 根（框架回显 source/DHCache），其余全 treeFetchError 或 40s 挂起。未出现任何连接串/口令/AK-SK/Token/JWT 密钥。

关键判据：127.0.0.1:* 快速(<0.3s) treeFetchError = 连接被拒（pod 内无 Envoy admin/本地监听）；40s 零响应 = 端口无 Service 映射被 DROP（kube-dns:80/:8080、logger:9200）。非 JSON/404 与连接失败在通道上不可区分，故「tree:null」不等于不存在。

重开条件：app-version 2.0.20 或 tree.version 1.0.121 变更、集群服务名/端口变化、有新 JSON 型内部服务上线、DHCache 出现 HIT、取数客户端改带集群 CA（https 内部面可再试）。