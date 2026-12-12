## 结论
30086 租户的 active 入账型领取叶全族在「0 首充、0 投注」自建会员上实测零入账。唯一可被客户端控制的是设备门请求头 `devicetype`（2=ANDROID_APP 通过；3=PC_H5 被 999003 拦；4/6 要求下载 APP；1 视为不存在记录）。门后仍被业务条件拦截，最终回包：
- receiveOne（tpl1 事件/人工发放）真实日志 → `41040 该奖励<0.01`；重复 → `该记录不存在`；注入 reward/amount 被忽略。
- returnGold/recv → dev2/4/6 `该奖励已领取`；dev3/缺省 `999003 下载APP`。
- sing(tpl3) → `code=1 singResult=1`（StatusError），需 needPay=50/needBet=100。
- getred(tpl7) → `999078 红包已被抢光`；redPackIndex redList=null。
- blindBox/openBlindBox → `免费次数不足`（freeNum=0/price=5）。
- request_reward activeId=103（tpl1 giveType5）→ `code=1 {rewardId:452047}` 创建人工发放申请（reward 未赋值=0，待后台审批）；activeId=102 → `410417 需完成首充`。
- tasks/receiveOne、receiveDuplBonus、receiveSignDulpBonus、rechargeFund/receive、svip/receiveSvip、tasks/vitality/revBox、receiveManualSend、receiveRegress、chop_one_knife/cutADeal（未配置）全部业务门。
- 邀请 89/90/91 promote_num=1、ipLimit=1/deviceLimit=1、canReceive=false；打码/存送 currentAmount=0；救援金 nowBet=0；幸运注单 receiveNum 未达成；出款专享 needWithdrawAmount=500000。

## 复现骨架
```python
# key=md5(SK+uid)[:16], IV=b'5421698523412578', AES-128-CBC(pad), body=base64
POST /hall/api/active/receiveOne   head devicetype:2   {"activeId":103,"receiveId":"<本号 receiveLogId>"}
# 判据：无 devicetype → 当前设备类型错误；devicetype:2 → 该奖励<0.01（=过设备门、缺奖励额）
POST /hall/api/finance/user/accountTotal  {}   # 前后 16 项对比，全 0 即无入账
```

## 交后续的线索
- activeId=103 的 request_reward 在 0 首充下可建申请（answers 客户端自填「总投注」），reward 由后台审批赋值；若后台审批面可低权触达，是潜在入账通道（需另查后台侧）。
- mode:4 + Android WebView UA 手法（kb#13806）在本网关无效；devicetype:2 手法（kb#13429）有效但不产生入账。