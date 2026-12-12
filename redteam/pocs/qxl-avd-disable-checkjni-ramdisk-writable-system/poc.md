# 钱小乐 AVD 动态环境：ro.debuggable=0 落地 + adbd offline 根因与恢复通道（截至 2026-11-11 意图2112）

## 结论链
1. **ro.debuggable=0 已稳定落盘**：-writable-system + 两轮 adb remount 后改 /system/build.prop 第70行（WRESET_TEST 复验通过）；ramdisk 属性覆盖法证否（被 system build.prop 压回 1）。
2. **adbd offline 根因 = 停服，非鉴权**：内核日志实锤
   `[133.241942] init: Command 'stop adbd' action=sys.usb.config=none && sys.usb.configfs=0 (/system/etc/init/hw/init.usb.rc:32) took 73ms and succeeded`
   即 `persist.sys.usb.config=none` → `sys.usb.config=none` → init 按 init.usb.rc:32 停掉 adbd。RSA 鉴权无关（adb_keys 与宿主 adbkey 同期生成，存在）。
3. **两条恢复通道均证否**：
   - emulator console（telnet 127.0.0.1:5554 → auth <token> → help）：全量命令表 help/ping/automation/event/geo/gsm/cdma/crash/kill/restart/network/grpc/power/redir/sms/avd/qemu/sensor/physics——**无 shell/exec**。
   - `-shell` 参数：ro.debuggable=0 下 init 不启动 console service（serial 仅 kmsg），`printf 'id\necho MARK_49\n' > emu_in.fifo`（直写 qemu stdin）零回显，grep MARK_49/uid=0 零命中。
4. **可行恢复通道（已备好，待执行）**：离线编辑 userdata 分区改持久属性。

## 恢复操作步骤（复现）
前置：
- AVD 目录 /root/.android/avd/test31.avd/
- sdk 自带 qemu-img 可用；**无 qemu-nbd**，流程必须 qcow2→raw→挂载编辑→转回。
- 工作数据分区真身 = `userdata-qemu.img.qcow2`（1GB qcow2 overlay，不是 raw backing 文件）。App 与 frida-server 均装在此 qcow2 工作副本内。

步骤：
1. `qemu-img convert -O raw userdata-qemu.img.qcow2 userdata_work.raw` → 得 6442450944 字节 raw（已实测完成）。
2. `mount -o loop userdata_work.raw /mnt/xxx`（ext4，可能需 offset；无 nbd 时 loop 即可）。
3. 编辑 `/data/property/persistent_properties`：把 `persist.sys.usb.config` 改为 `mtp,adb`（该文件为二进制 key\0value\0 格式，注意保持长度或用 python 重写）。
4. `qemu-img convert -O qcow2 userdata_work.raw userdata-qemu.img.qcow2` 转回，替换原 qcow2。
5. 重启模拟器 → adb devices 应恢复 **online**（ro.debuggable 保持 0）。
6. `am start com.shuqu.banyanrich` 观察能否跨过 CheckJNI SIGABRT；若进程存活，`frida -U -p <pid>` attach 跑 hook.js 抓 NativeNet/okhttp 鉴权头。

## 失败常见原因
- 直接改 raw 后忘记转回 qcow2 / 模拟器还开着就覆盖文件 → 改动丢失。
- persistent_properties 二进制格式被按文本 sed 破坏 → 属性加载失败，卡开机。
- qemu-nbd 不存在却按 nbd 教程操作 → 不可行，必须走 raw+loop。
- 试图用 emulator console / -shell 拿 shell → 已证否（见上）。

## 证据
本机 ARTEX work 节点 2026-11-11，Android emulator 37.3.9；shell.log / emu.log / convert.log 存 /opt/artex/data/tasks/18/i2112/。