---
title: 台电 T50 Plus 序列号与芯片 UID 可读性实测
description: 用 adb 在 Teclast T50Plus（UMS9230）上实测设备序列号、SoC UID、Keystore 能力，并区分 adb 身份与 App 身份
created: 2026-12-08 15:39
modified: 2026-12-08 15:39
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [adb, android, device-fingerprint, keystore, unisoc]
task: 实测平板序列号/CPU 序列号可读性，判断第三方 App 能否自己读到
session: 2026-12-08 台电 T50 Plus 实测
---

# 任务

派单：用 adb 实测 USB 连接的平板（派单写的是台电 T50 Plus / MediaTek Helio G99），读设备序列号与 CPU 序列号，并判断第三方 App 能否读到；顺带查 Keystore 硬件能力。只读，不 root。

# 怎么做

1. `adb devices -l` 确认在线：J045BACGEK00007700，product/model/device 均为 T50Plus。
2. 逐条读 getprop、`/proc/cpuinfo`、device-tree、soc/efuse 节点、UFS/块设备节点，原样记录输出与报错。
3. 发现设备实际为 Unisoc UMS9230（`ro.soc.manufacturer=Spreadtrum`），非派单所写的 MediaTek G99；如实记录，未按派单假设改写。
4. eMMC CID 路径全部不存在（设备是 UFS，块设备为 sda），改查 UFS/SCSI 节点与 Unisoc `sprd-uid` misc 节点。
5. 区分身份：先查 `io.deeppad.deepone`（不可调试，targetSdk 28），改用可调试的 `com.deepone.voiceprobe` 以 `run-as` 复跑文件/属性读取；第一次 run-as 因本地 shell 吃掉引号误以 shell uid 2000 执行，修正引号后重跑。
6. 查 keymint/keymaster 服务、`/dev/trusty-*`、`pm list features` 判定 TEE/StrongBox。

# 结果

- 设备序列号：adb shell（uid 2000）可读 `J045BACGEK00007700`；App 身份 `getprop ro.serialno` 返回空字符串，`/proc/device-tree/serial-number` Permission denied。
- SoC UID：仅 `/sys/devices/platform/sprd-uid/misc/sprd_uid/uid` 一处，shell 与 App 身份均 Permission denied；`/proc/device-tree/sprd,sc-id` 亦 denied。
- `/proc/cpuinfo` 无 Serial/Hardware 字段，App 可读但无标识信息。
- Keystore：KeyMint AIDL 服务存在，Trusty TEE 存在（`/dev/trusty-ipc-dev0`），无 StrongBox feature。
- Android ID（`daecfe3ae81f48d`）shell 可读，App 无需权限即可读（平台通识）。

# 交付物

本文件；实测原始输出见最终回报表格。未写任何设备文件，未 root，未装卸 App。

# 反馈

无。
