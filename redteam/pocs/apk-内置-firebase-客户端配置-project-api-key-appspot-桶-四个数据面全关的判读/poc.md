从 APK resources.arsc 拿到 project_id / google_api_key / *.appspot.com 之后，别只看「key 能用」就以为能读用户库，用下面这套对照一次性判死或判活（全部零凭据、无需 OAuth）：

1) 先证项目真实性（关键，避免把「key 无效」误判成「数据面关闭」）
   GET https://firestore.googleapis.com/v1/projects/<PID>/databases/%28default%29/documents:listCollectionIds?key=<K>
   - 403 "Cloud Firestore API has not been used in project <PID> before or it is disabled" → 项目真实、key 属于该项目的消费者，但 Firestore 没启用 → 该面永久关闭（无法绕过，API 级禁用）。
   - 403 "Permission denied on resource project <PID>" (CONSUMER_INVALID) → key 不属于该项目或项目不存在。
   注意：/documents?pageSize=300 这种裸路径在 API 未启用时返回 Google 前端 HTML 404，且随机项目同形，不能当判据；必须用 :listCollectionIds / :runQuery。

2) Firestore 集合探测批量（同一句 403 说明全部无意义，不必逐个纠结）：
   /documents/{users,profiles,members,accounts,customers,userProfiles,registrations} 与 POST :runQuery

3) RTDB 五形态一起打：
   https://<PID>-default-rtdb.firebaseio.com/.json?auth=<K>
   https://<PID>.firebaseio.com/.json?auth=<K>
   https://<PID>-default-rtdb.{us-central1,asia-southeast1,europe-west1}.firebasedatabase.app/.json
   判据：404/32B '{"error":"404 Not Found"}' = 无库；401 '{"error":"Permission denied"}' = 库存在但规则拒绝（值得继续找泄漏 token）；200 = 直接读。
   必须配随机项目做同形对照。

4) Firebase Storage / GCS 桶存在性 vs 匿名权限（最容易误判的一处）：
   GET https://firebasestorage.googleapis.com/v0/b/<PID>.appspot.com/o   → 403 "Permission denied." = 桶存在但匿名拒；404 "Not Found." = 桶不存在（用随机桶对照）。
   GET https://storage.googleapis.com/<PID>.appspot.com/?list-type=2 → 403 AccessDenied = 桶存在、匿名无 list；404 NoSuchBucket = 不存在。
   GCS JSON API storage/v1/b/.../o?key= 不接受 API key（401 Anonymous caller），别拿它当授权通道。
   新式项目默认桶名 <PID>.firebasestorage.app 也要试（404 = 不存在）。

5) Auth 面只做只读判读：
   GET https://www.googleapis.com/identitytoolkit/v3/relyingparty/getProjectConfig?key=<K>
   POST .../v1/accounts:signInWithPassword?key=<K>（假账号，别 signUp）
   400 CONFIGURATION_NOT_FOUND = Firebase Auth/Identity Platform 未配置 → 没有账号枚举面；返回 EMAIL_NOT_FOUND/INVALID_PASSWORD 才是已启用。

6) Hosting：https://<PID>.{firebaseapp.com,web.app}/__/firebase/init.json → 404 Site Not Found = 无 Hosting。

阴性收口口径：Firestore API-disabled + RTDB 404（随机同形）+ Storage 403/桶存在 + Auth CONFIGURATION_NOT_FOUND + 无 Hosting ⇒ 该 Firebase 项目仅作客户端 Crashlytics/Analytics 配置，不构成 PII 数据面；唯一遗留价值是「桶存在」——日后若拿到任一 firebasestorage 下载 URL（含 token）或对象 key，可回来复测对象级读权限。