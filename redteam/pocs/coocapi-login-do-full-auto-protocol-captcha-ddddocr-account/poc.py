# coocapi login.do 全自动打法（协议+验证码+账号oracle）

## 协议（bundle 源码级确认）
- POST https://103.41.0.227/channelManager/user/login.do，Host: coocapi.shurongdai.cn，form 编码（JSON→20008）
- unionId = AES-CBC-PKCS7(username, key=b"0f6wM64BryXkXElwz7aXukmO"(24B→AES-192), iv=b"hermes_user_data") 密文 hex 大写
- password = sha256(明文).hexdigest()[:32]
- 固定字段：appId=12, osType=1, deviceId=1, graphicVerificationCode=<OCR>, graphicId=<getCaptcha 的 id>
- 验证码：POST /channelManager/user/getCaptcha.do (form: appId=12) → {id, pic=base64 PNG 95x36 4-6字符}；ddddocr 单发命中60-80%，错码返回 20028 后【重取新验证码】重试（同一 graphicId 对码一次性消费）

## 错误码 oracle（账号枚举器）
- 20014 账号不存在 → 用户名不占位
- 10401 账号或密码错误 → 账号真实存在
- 10403 登录失败5次,冻结30分钟或修改密码 → 锁定（5次/30min，144次/天/账号，慢速字典可行）
- 20028 图形代码验证失败 → OCR 没中，换码重试；20008 缺参（含空验证码）

## 本靶标实测结论
- 真实账号命中：18888888888（10401）；~100 候选（连号/重复数字/admin/test/公司名）仅此一个
- getChannelIdList.do 在源站 404；checkToken.do 无会话 10201
- 工具脚本：cooc/cooc_login.py（Cooc 类：login(u,p) 自动打码重试）