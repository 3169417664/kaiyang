根因：curl --data-binary 在未显式指定 Content-Type 时默认 application/x-www-form-urlencoded；本站 /hall/api 的 chipher 密文体虽能被网关透传，但业务侧按 JSON 解析请求元信息/体时，缺 Content-Type 会导致 DTO 字段全部读不到，统一回 41032006『xx为必填字段』或『参数异常』。
对照实测（同端点同密文体同删 token 头，仅差该头）：
- 无 CT：modifyWithdrawPass {"withdraw_pass":...,"secondVerify":{"type":0}} → 89B『withdrawPass为必填字段』（假阴性）
- CT: application/json：同 body → 146B 41031247『安全配置有更新，请再次操作』extra.verifyMethods.loginPass=true（业务门，与历史 #21530 一致）
- passQuint：无 CT 79B『id为必填字段』→ 加 CT 146B 41031247
- verifyModify {"type":2}：无 CT 74B『参数异常』→ 加 CT 200/620B code:1 明文题库
判据：凡『xx为必填字段』/『参数异常』类响应，先检查请求是否带 Content-Type:application/json，否则一律视为假阴性不得作为 DTO/枚举判断依据。