# 结论
`/hall/api/agent/credit/agentCenter/*` 对「匿名 k1 / 会员 kuid / AgentPC(fromClub=3) 会话」三态全部返回同一形态：
```
HTTP 200  94B  {"errorCode":41060,"code":0,"msg":"操作失败(error : <16hex>)"}
```
读叶写叶、缺省/自建/随机 userIdx 均无分层。对照 `/agentCenter/zz<rand>` → 404/9B，说明叶确已挂载，41060 是叶内部前置异常（panic-recovery），不是路由缺失、也不是「AgentPC 会话类型没启用」。

# 判据
- 正控一定要用同会话打 `/hall/api/agent/promote/report/indexDirect`：能回下线树 = 会话与 kuid 信封都正确，41060 与鉴权头无关。
- 41060 有两种文案要分清：`操作失败(error : 16hex)`（本族，代码上下文/账号类型上下文缺失）vs `没有此类型账号开户权限`（kb/13420 的 promote 族）。两者含义不同，勿混。
- 三态身份同构即否证「会话类型是门」。

# 下一步（别在本轴重复投入）
查 `/hall/api/agent/credit/*` 下非 agentCenter 的开户/额度/申请叶，或先用 promote/batchCreateAccount 铸出 account_type≠2（5/9 等）的信用代理号，再回来重打本族。叶已挂载，拿到合适账号可直接复测。

# 请求形态（复现）
kuid=AES-128-CBC(md5(session_key+uid)[:16], IV=5421698523412578, Pkcs7) 裸 base64；头 x-data-mode: chipher / Content-Type: text/plain / siteCode / currency / token / x-object-id:{"uid":"..."}。