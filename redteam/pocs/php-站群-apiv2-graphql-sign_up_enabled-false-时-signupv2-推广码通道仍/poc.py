#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# PHP 站群 APIV2/GraphQL —— sign_up_enabled=false 下推广码注册通道未封
# 链路：AddProxyPromo(代理自建推广码) -> 匿名 SignUpV2(promo_code) -> team_member_common_info 取证
# 仅用于自建测试账号；串行 >=13s；必须直连（trust_env=False / curl --noproxy '*'）

import json
import sys
import time

import requests

HOST = sys.argv[1] if len(sys.argv) > 1 else "https://<HOST>"
PROXY_TOKEN = sys.argv[2] if len(sys.argv) > 2 else "<下级代理 authorization token>"
APP_KEY = sys.argv[3] if len(sys.argv) > 3 else "<app_key>"
TAG = "artex-test"

URL = HOST.rstrip("/") + "/APIV2/GraphQL?l=zh-cn&pf=web&udid=x"
S = requests.Session()
S.trust_env = False
S.verify = False


def gql(query, variables=None, token=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["authorization"] = token
    body = {"query": query, "variables": variables or {}}
    r = S.post(URL, data=json.dumps(body), headers=headers, timeout=30)
    try:
        return r.status_code, r.json()
    except Exception:
        return r.status_code, r.text


def signup(account, password, promo_code):
    q = ("mutation($app_key:String!,$account:String!,$password:String!,$promo_code:String!)"
         "{SignUpV2(app_key:$app_key,account:$account,password:$password,promo_code:$promo_code)"
         "{user_id token}}")
    return gql(q, {"app_key": APP_KEY, "account": account,
                   "password": password, "promo_code": promo_code})


def main():
    # ---- 0) 基线：确认确实处于 sign_up_enabled=false ----
    print("[0a] 无码注册（对照）")
    print(json.dumps(signup("probe" + str(int(time.time())), "<REDACTED>", ""), ensure_ascii=False)[:400])
    time.sleep(13)
    print("[0b] 假码注册（对照）")
    print(json.dumps(signup("probe" + str(int(time.time())), "<REDACTED>", "ZZ0000"), ensure_ascii=False)[:400])
    time.sleep(13)

    # ---- 1) 代理自建推广码 ----
    percents = [{"k": "proxy_percent_lottery", "v": "5"}] + [
        {"k": k, "v": "0"} for k in (
            "proxy_percent_vrbet", "proxy_percent_pp", "proxy_percent_mw",
            "proxy_percent_pkt", "proxy_percent_db", "proxy_percent_acewin",
            "proxy_percent_kgc", "proxy_percent_cq9", "proxy_percent_fb",
            "proxy_percent_btisp", "proxy_percent_dbr", "proxy_percent_panda",
            "proxy_percent_combo", "proxy_percent_gcjdb", "proxy_percent_gcfc",
            "proxy_percent_gcpg", "proxy_percent_gchrg", "proxy_percent_gcchoice",
            "proxy_percent_gccrown",
        )
    ]
    q = "mutation($p:AddProxyPromoInputObj!){AddProxyPromo(proxy_promo:$p)}"
    v = {"p": {"proxy_type": "ProxyMember", "user_level": "Enum0",
               "allow_chat_parent": True, "dual_mode": "Enum0",
               "description": TAG, "proxy_percent_data": percents}}
    print("[1] AddProxyPromo:", json.dumps(gql(q, v, PROXY_TOKEN), ensure_ascii=False)[:400])
    time.sleep(13)

    print("[1b] 回读 promo_code（proxy_promo_page）")
    print(json.dumps(gql("{ User { proxy_promo_page { id promo_code } } }", {}, PROXY_TOKEN),
                     ensure_ascii=False)[:800])

    promo_code = input("从上面取 promo_code 填入后回车: ").strip()

    # ---- 2) 匿名走推广通道注册 ----
    account = "qa" + str(int(time.time()))[-8:]
    st, res = signup(account, "<REDACTED>", promo_code)
    print("[2] SignUpV2(promo_code):", st, json.dumps(res, ensure_ascii=False)[:500])
    uid = res.get("data", {}).get("SignUpV2", {}).get("user_id")
    time.sleep(13)
    if not uid:
        return

    # ---- 3) 归属取证 ----
    q3 = ("{ User { team_member_common_info(user_id:%s) { user_id user_level proxy_level "
          "proxy_level_name register_source register_source_link } } }" % uid)
    print("[3] 归属:", json.dumps(gql(q3, {}, PROXY_TOKEN), ensure_ascii=False)[:800])
    print("判据: register_source == PromoLink 且 register_source_link 含 /code/%s/ 即成立" % promo_code)
    print("清理: mutation { DeleteProxyPromo(proxy_promo_id:<id>) }  （注意：无删用户 mutation）")


# ---- 原始请求形态（curl 等价，便于手搓）----
# curl -sk --noproxy '*' -H 'content-type: application/json' -H 'authorization: <代理token>' \
#   -X POST 'https://<HOST>/APIV2/GraphQL?l=zh-cn&pf=web&udid=x' \
#   --data '{"query":"mutation($p:AddProxyPromoInputObj!){AddProxyPromo(proxy_promo:$p)}","variables":{"p":{...}}}'
#
# curl -sk --noproxy '*' -H 'content-type: application/json' \
#   -X POST 'https://<HOST>/APIV2/GraphQL?l=zh-cn&pf=web&udid=x' \
#   --data '{"query":"mutation($app_key:String!,$account:String!,$password:String!,$promo_code:String!){SignUpV2(app_key:$app_key,account:$account,password:$password,promo_code:$promo_code){user_id token}}","variables":{"app_key":"<app_key>","account":"<acct>","password":"<REDACTED>","promo_code":"<CODE>"}}'

if __name__ == "__main__":
    main()