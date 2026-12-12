# DZap Fuse API /v1/user/positions —— chainId 非标量形态使链过滤条件被静默丢弃
#
# 前置条件（缺一不可）
#   1) 零凭据：不需要 x-api-key / Cookie / Authorization（docs 声明 every endpoint works without a key，实测无 key 亦 200）
#   2) account：任一合法 EVM 地址即可（下列示例为文档公开地址，非他人私密信息）
#   3) provider：必填且需受支持，实测 uniswap / aave 可用
#   4) 网络：必须 --noproxy '*' 直连（走本机或平台代理 → 边缘改写/TLS EOF = 全阴性假结论）
#   5) 频控：x-ratelimit-limit: 60 / x-ratelimit-window: 60，串行间隔 ≥3s
#
# 判据：标量基线 count=N(仅 1 条链) → 非标量形态 count=M(M>>N) 且 position.chainId 出现多条链
# 最强判据：传一个"不存在的链"(如 999999) 也返回全链 —— 正常过滤应返回空列表

H='https://zap.dzap.io'
A='0x99BCEBf44433E901597D9fCb16E799a4847519f6'   # 公开文档示例地址，可换成任意合法 EVM 地址
P='uniswap'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
Q="$H/v1/user/positions?account=$A&provider=$P"
probe() {   # $1 = chainId 的原始 query 片段（未编码写法的直观形式）
  printf '%-32s ' "$1"
  curl -sS -k --noproxy '*' -A "$UA" "$Q&$1" -w ' [%{http_code}]\n' \
    | jq -c '{count:.data.count, chains:([.data.positions[].chainId]|unique)}' 2>/dev/null \
    || echo '<<非 JSON：可能被边缘拦截或参数被拒>>'
  sleep 3
}

# ------ 0) 基线：单一合法标量，链过滤应当生效 ------
probe 'chainId=1'
# 期望 {"count":1,"chains":[1]}   ← 若此项就返回多链，说明该账户本身跨链，换地址重测

# ------ 1) 主判据：数组形态 ------
probe 'chainId%5B%5D=1'
# 实测 {"count":6,"chains":[1,1868,8453]}   ← 过滤条件被整体丢弃

# ------ 2) 同一失效模式的其它五种形态（任一命中即可定性） ------
probe 'chainId=abc'            # 非数字
probe 'chainId%5Bfoo%5D=1'     # 对象键
probe 'chainId%5B%24ne%5D=1'   # 操作符注入（$ne）
probe 'chainId%5B%5D='         # 空数组
probe 'chainId%5B%5D=999999'   # 不存在的链：仍返回全链 ⇒ 条件确实被丢弃
# 实测五种全部 {"count":6,"chains":[1,1868,8453]}

# ------ 3) 反向对照：标量与数组同名共存时标量生效 ------
probe 'chainId%5B%5D=8453&chainId=1'
# 实测 {"count":1,"chains":[1]}  ⇒ 接口按标量过滤，仅"无法解析为标量"时整体丢弃条件

# ---- 失败/判否的常见原因 ----
#  * 走代理（未加 --noproxy '*'）→ TLS 握手失败 / 响应被边缘改写 → 全形态都"正常"，假阴性
#  * provider 不在白名单 → 4xx（换 uniswap / aave 重试）
#  * account 格式非法 → 400（先跑基线确认参数拼装正确）
#  * 全部形态都返回 400 或空集 → 该校验已修复为严格类型校验，本条作废
#  * 返回 HTML/WAF 页 → 先看 status 字段是否为 success，确认打到业务代码而非拦截层