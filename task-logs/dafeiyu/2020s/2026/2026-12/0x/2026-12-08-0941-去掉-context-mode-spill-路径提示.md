---
title: 去掉 Context Mode 的 spill 路径提示，重建 runtime 与 APK
description: 删除 tool-result-index 里指向 spill 全文的提示句与 saveFullText，保持 6 行上限；服务器重打 runtime、本地重打 1.1.5 APK；装 Pad 时设备从 adb 消失，安装未完成
created: 2026-12-08 09:41
modified: 2026-12-08 09:41
type: task-log
status: draft
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, Context Mode, runtime, APK, DeepPad]
task: 去掉 spill 全文路径提示，重建 runtime → APK → 装 Pad
session: 2026-12-08 09:20–09:41
---

# 派单

去掉 `replacement()` 里的 spill 路径提示（`If ctx_search is not enough, the full text is at ${path}.`），保持 6 行上限；重建 runtime（服务器）→ 重建 APK（本地）→ 安装到 Pad。版本号保持 1.1.5，不改 pubspec.yaml。

# 做法

1. 进入时工作区已有未提交改动：`replacement()` 已删掉那句提示，但 `path` 参数、`saveFullText()` 及其 `Promise.all` 还在，测试仍断言旧文案。
2. 改 `runtime/bridge/omni-context/tool-result-index.mjs`：删掉 `saveFullText()`（其唯一消费者就是那句提示）、去掉 `path` 参数与并行调用；`bestPart` 的 `picked.size >= 6` 未动。
3. 改 `runtime/tests/omni-context-result-index.test.mjs`：harness 去掉 spillStore，原 spill 测试换成「提示只指向 ctx_search、不出现 spill 路径」；`node --test` 12/12 通过。
4. rsync runtime 到服务器，`build-runtime.sh` 全量重建两 ABI（09:22–09:31）：x86_64 `…-024673daf2cc`、arm64 `…-ff2f29e127a1`；解包 arm64 rootfs 核对 `/opt/dsh-app/omni-context/tool-result-index.mjs` 已无提示、无 saveFullText、仍有 6 行上限。回传后双端 sha256 一致（arm64 `ad1b1227…`，x86_64 `1cf1c011…`）。
5. `tooling/build-apk.sh` 编 release arm64：`dsh-go 1.1.5 (12080935, 2026-12-08 09:35 UTC+8)`，Gradle 166.5s；APK 内 `runtimeVersion = …-ff2f29e127a1`、`rootfsSha256 = ad1b1227…`，与服务器构建一致；解包核对 mjs 已是新版本。
6. `adb install -r` 时 `adb: no devices/emulators found`；`adb devices` 从 09:34 还能看到 T50Plus（J045BACGEK00007700），09:40 后列表为空，USB 总线上也看不到设备。重试、`adb reconnect` 均无效。

# 结果

- 代码与测试：完成。6 行上限不变，模型只剩 ctx_search 一条检索路径。
- runtime：完成，服务器与本地产物哈希一致。
- APK：完成，`app/build/app/outputs/flutter-apk/app-arm64-release.apk`（233.5MB，versionCode 12080935 > 已装 12080034）。
- 装 Pad：**未完成**，设备从 adb 消失，需要确认平板是否还插在 USB 上、是否已解锁并允许 USB 调试。

# 异常

- 平板在编译期间掉线；不是 adb server 问题（已重启过）。
- 进入本轮时工作区已有「删提示句」的未提交改动，来源不明（上一轮或并行会话），本轮在其上补齐了死代码与测试。

# 交付物

- 改动：`/Users/wangh/DeepOne/runtime/bridge/omni-context/tool-result-index.mjs`、`/Users/wangh/DeepOne/runtime/tests/omni-context-result-index.test.mjs`（均未提交）
- 日志：`/tmp/build-runtime-115b.log`、`/tmp/build-apk-115b.log`
- APK：`/Users/wangh/DeepOne/app/build/app/outputs/flutter-apk/app-arm64-release.apk`
