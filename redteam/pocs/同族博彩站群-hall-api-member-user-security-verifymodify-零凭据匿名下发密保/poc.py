POST /hall/api/member/user/security/verifyModify
headers: siteCode:526 / currency:CNY / language:zh / platformType:5 / x-data-mode:chipher / Content-Type:application/json，完全删 token 头
body: AES-128-CBC(key=md5(token+md5(token))[2:18], IV=5421698523412578) 后裸 base64 的 {"type":2}
响应(解密): 200/620B {"code":1,"msg":"返回成功","data":{"type":"密保问题","info":{"question":[{"id":1,"question":"你爸爸叫什么名字？"},{"id":2,"question":"你妈妈叫什么名字？"},{"id":3,"question":"你的手机号是多少？"},{"id":4,"question":"你老婆叫什么名字？"},{"id":5,"question":"你女朋友叫什么名字？"},{"id":6,"question":"你是哪里人？"},{"id":7,"question":"世界上最靓仔的人叫什么名字？"}]}}}
注意： Content-Type 必须显式 application/json，否则服务端回 74B 参数异常（form 解析假阴性）