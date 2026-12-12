# 两运营面板大字典在线凭据强度验证（脚本修复 + 重启）

## 前置条件
- 已知两个单密码运营面板登录入口：
  - mangshe：`https://<origin-ip>/login`（POST password）
  - mumu：`https://<domain2>/mumu/`
- 两个面板均：无验证码、无登录限速、无封禁机制（实测各连续 3 次错误口令探测，回显正常 200/303 失败信号，无拦截页）。
- 字典：xato + Pwdb top100 万合并去重，共 1,641,036 条。
- 工具：python3 + requests，24 线程。

## 复现步骤
1. 面板存活/无限速判别（拿「可打」证据）：
   ```
   POST /login  body: password=test$RANDOM   # 连续3次
   ```
   判据：正常失败回显（mangshe 200 / mumu 303），无封禁页/无延迟增长。
2. 爆破脚本要点（踩坑修正）：
   - 用 `python3 -u` 或对日志文件显式 flush —— 前一版脚本因 stdout 块缓冲 + 无人保存，进程退出后无任何输出，看起来像"在跑"实际是僵尸；
   - 24 线程 + 日志 unbuffered + 命中（HIT）立即落盘 HIT.txt；
   - 建议每 N 条打一条 progress 行（如 `progress 20000 370`）方便核对速率与进度。
3. 后台长跑：
   ```
   setsid nohup python3 -u brute2.py > brute.log 2>&1 &
   ```
   setsid 脱离会话，防止 SSH/终端断开杀进程。

## 实测速率
- 20,000 次 / 370 秒 ≈ 54 req/s（两面板合计有效速率）。
- 全量 1,641,036 条预计 ≈ 8.4 小时。

## 判据
- 命中：登录响应出现成功信号（200 登录态/303 跳转后带会话）→ 立即写 HIT.txt。
- 未命中：日志跑完 dict size 全量且 progress 达到 1,641,036，无 HIT。

## 失败常见原因
1. **僵尸进程假象**：脚本无 -u / 无日志落盘 → 进程早死但交接时被当作"运行中"。接手时先 `ps` 查 PID、看日志 mtime。
2. **缩进 bug**：修改脚本后重启前先 `python3 -m py_compile` 快速自检。
3. 面板临时 5xx / DNS 变化导致线程全挂——日志里 progress 停滞即可发现。
4. 字典未去重导致重复消耗时间；务必 set() 去重后再跑。