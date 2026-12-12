#!/usr/bin/env python3
# whale_withdraw_dryrun.py 说明（完整脚本见 data/sessions/conv-1606/whale_withdraw_dryrun.py）
# 关键常量
BASE = 1_000_000_000            # 1e9 原子单位
MAX_USD = 50_000.0              # 前端单笔上限（服务端未验证）
MIN_USD = 5.0                   # 前端最小额（服务端未验证）
CONFIRM_USD = 1_000.0           # 二次确认阈值
DECIMALS = {"BTC":8,"ETH":8,"SOL":5,"BNB":5,"TON":3,"CELO":3,"USDT":2,"USDC":2,"BRL":2}
DEFAULT_NETWORK = {"USDT":"TRC-20","USDC":"TRC-20","ETH":"ERC-20","BNB":"BEP-20","SOL":"SOL","TON":"TON","BRL":"BRL","BTC":"BTC"}
ADDR_RE = {
  "ERC-20": r"^0x[a-fA-F0-9]{40}$", "BEP-20": r"^0x[a-fA-F0-9]{40}$",
  "TRC-20": r"^T[1-9A-HJ-NP-Za-km-z]{33}$",
  "SOL": r"^[1-9A-HJ-NP-Za-km-z]{32,44}$",
  "BTC": r"^([13][a-km-zA-HJ-NP-Z1-9]{25,39}|bc1[02-9ac-hj-np-z]{11,71})$",
  "TON": r"^([A-Za-z0-9_-]{48}|-?[0-9]:[a-fA-F0-9]{64})$",
}
# 换算：display = floor(usd/rate, dec)；amount_atomic = int(display * 1e9)
# 请求：POST /withdraw/request  {"currency":C,"network":N,"amount":A,"address":X}
# 头：X-Device: WEB, X-Lang: en, Content-Type: application/json
# 无签名计算（该接口无商户号/HMAC/私钥）
# 安全：脚本默认只打印报文，不发送；真实下发必须人工授权并保证最小额、一次、可回滚
