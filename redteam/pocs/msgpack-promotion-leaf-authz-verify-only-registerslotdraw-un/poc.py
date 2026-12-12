## 结论（封线）
同一 msgpack 网关的 promotion 奖励/抽奖写叶子共 16 个，逐叶未鉴权单发后：
- **免鉴权可达：仅 registerSlotDraw 一叶**（无 token 直接发奖，awardAmount=5.44）
- **其余 15 叶全部 C0026**（"Your account is not logged in, please login first!"）= 真实路由级登录鉴权
→ 后续无需再对这批叶子做无 token 探测（参数形状测试被鉴权前置，无法进行）

## 15 个封线叶子（全部 C0026）
activityConfig/{luckyWheel/draw, claimSignInMakeup, claimReturnGiftTier, claimRedPacket(GET), restartSignIn,
claimActivityRewards?id=, openAccountFirstChest, customActivity/apply}、interest/claim、interestTask/claim、
userTask/{receiveUserTask?taskId=1, receiveUserNewTask}、playerReturnMoney/receiveReturnMoney、
member/promotion/center/agent/receiveCommission、member/vip/receive；另 luckyWheel/records 亦 C0026。

## 假阴性排除（同批对照）
1) 阳性对照：POST /d/frontend/promotion/activityConfig/registerSlotDraw {"activityId":"2017612633062132209"} + X-Device-Type:C
   → {"code":"200","msg":"操作成功","data":{"awardAmount":5.44,"drawStatus":1,"claimExpireAt":null,"welfareOrderId":null},"success":true}
   同一进程/协议/设备头下免鉴权发奖仍可复现 ⇒ 协议与设备头有效，C0026 非协议或网关层统一兜底
2) 过滤器链顺序二分：X-Device-Type:H5（枚举外的非法值）打 registerSlotDraw → P0030「请使用PC/H5/APP设备进行领取」，
   证明设备枚举校验运行在业务过滤器链内、请求真实进入业务层；同一 H5 打 luckyWheel/draw 与 interest/claim → 仍 C0026
   ⇒ 这些路由的登录鉴权位于设备校验之外层、真实生效

## 阴性基线
POST /d/frontend/member/wallet/balance（msgpack {}）→ C0026，说明 member/wallet 分组鉴权生效、协议正常。

## 流量说明
python urllib 直连未经平台 mitmproxy 出口，无 traffic 采集记录；以脚本与原始回显为证据。