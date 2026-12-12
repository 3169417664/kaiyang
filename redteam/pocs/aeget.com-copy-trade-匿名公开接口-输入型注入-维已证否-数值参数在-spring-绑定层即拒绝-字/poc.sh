实测矩阵（22 发，串行 2s）：
L01 leader-list-v2 基线 200/4705/e7bcfa6c
D01 leader-detail-v2?leaderId=2949 200/354
D02 leaderId=999999999 200/212（data 全 null 骨架）
D03 leaderId=2949' 200/45 invalid param
D04 leaderId=2949 and 1=1 200/45（同 D03）
D05 leaderId=2949 and 1=2 200/45（同 D03）
D06 leaderId=-1 200/212（同 D02）
D07 leaderId=1e309 200/45
L02 nickName=zzqx25980 200/78
L03 nickName=' 200/78（同 L02）
L04 nickName=' and 1=1-- 200/78
L05 nickName=' and 1=2-- 200/78
L06 nickName=\ 200/78
L07 sortType=' 200/4705（同基线）
L08 sortType=income' and 1=1-- 200/4705
L09 id=2949 200/4700（游标分页生效）
L10 id=2949' 200/42 invalid_id
L11 limit=-1 200/54 Interval Service Error
L12/L13 sortDirection 布尔对 200/4705 同基线
L14/L15 direction 布尔对 200/4705 同基线
附带：参数校验失败类响应耗时固定 6.2–6.3s（正常 0.5–1.1s），是固定错误处理延迟，不是时间盲注判据。
产物：/opt/artex/data/tasks/4/i25980/