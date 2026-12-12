# 判型三步（每步 1 条请求即可定性）
C=(curl -sk --noproxy '*' --resolve <host>:443:<ip>)
# 1) form 基线：应当 200 + "ok"(3B) = 早退分支，参数未进业务逻辑
curl "${C[@]}" -X POST -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'code=ZQtest&address=0x00&type=1&domain=x.invalid' https://<host>/api/mm.php
# 2) form 类型混淆：code[]=1 → 仍 "ok" 且无 Warning ⇒ 确认 form 未解析
curl "${C[@]}" -X POST --data 'code[]=1&address=0x00&type=1&domain=x.invalid' https://<host>/api/mm.php
# 3) JSON 基线：code 为非空字符串 → 200/0B = 已进入写分支（0B 不是"没解析"）
curl "${C[@]}" -X POST -H 'Content-Type: application/json' \
  --data '{"code":"ZQtest","address":"0x00","type":"1","domain":"x.invalid"}' https://<host>/api/mm.php
# 注：query/form 里传数组不会触发 trim() Warning；只有 JSON 里的数组值会（mm.php:40）
# 读侧 oracle：/api/logs|uploads/<name>.php 404/138=文件不存在（.php 可越过前缀 deny）；<name>.txt 恒 403 不可判定