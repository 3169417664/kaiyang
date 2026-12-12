# 60.205.204.35:9000 default 桶 2025/2026 前缀阴性 + 匿名 DELETE + upload 目录结构

## 结论（2026-11-11 实测）
1. prefix=2025/ → KeyCount=0；prefix=2026/ 仅安全验证探针残留。业务附件止于 2024-01（与条目604互证）。该桶非 25-26 用户 PII 数据源。
2. 匿名对象级 DELETE 成立：curl -X DELETE http://60.205.204.35:9000/default/<key> → 204，无需凭据（本桶此前只确认 读+列+经upload间接写）。
3. UltraCRM /webcall/http/upload（39.107.141.153:8080）落地路径 = default/<服务器当年>/chat/guest-<selected>/：
   - selected 参数(=前端 myGuest.gid) 完全可控、按字面量拼接（selected=../2025 → 目录字面量 "guest-../2025"，不规范化）；
   - filename 恒取 basename（../../../、..%2F、....//、绝对路径、子目录前缀全部落到 guest-1/p.txt）；
   - 年份段由服务器日期生成，无法经上传触碰 2025/ 或其它年份。
   
## 用法
拿到同族 UltraCRM/MinIO 组合时：判断 PII 数据价值直接 prefix=<年份>/ 列举即可；要枚举目录不要试 filename 穿越（死路），只有 selected 一个可控目录段；清理探针用匿名 DELETE。