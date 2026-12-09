---
title: 服务器构建 DeepOne runtime 并编译装机验收
description: 把 runtime 源码同步到 14.103.26.104 构建 arm64-v8a rootfs，回传后在 Mac 编译 APK，安装到 Pad 并验证 notice 与 web_search/web_fetch
created: 2026-12-09 19:16
modified: 2026-12-09 19:16
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [deepone, runtime, apk, 装机, 验收]
task: 在服务器构建 DeepOne runtime，回传后编译 APK 并装机验收
session: 2026-12-09 晚上
---

# 做了什么

1. 读构建文档，发现 `server/deepone-build/` 已不存在，流程以内置脚本 `runtime/build-runtime.sh` 与 `DeepOne本地编译流程.md` 为准。
2. 备份服务器旧产物：`/root/backups/DeepOne-runtime-out-20261209-1830`。
3. rsync 本地 `runtime/`（排除 out/out-tawcroot/.cache/.work）到 `root@14.103.26.104:/root/DeepOne/runtime/`。
4. 服务器 `bash build-runtime.sh arm64-v8a`：18:30:38–18:33:23 成功，runtimeVersion `r15-dsh0.2.2-rc.1-node24.22.1-ubuntu24.04.5-9a22737398ba`，rootfs 149.3 MiB，ELF 835 个，wrong-arch 0。
5. 回传 rootfs/manifest/licenses/jniLibs 与 out/manifest.json；rootfs sha256 `779b1b24…6bcae` 与 manifest 一致。rootfs 内确认 `opt/dsh-app/deepone-core/notice.mjs` 存在、`opt/dsh-go/dsh-go-bridge/cordis.patch.yml` 含 `deepone-core-notice` 注册。
6. Mac 编译 APK：versionName 1.1.6，versionCode 12091837，233,053,409 字节，Gradle assembleArm64Release 163.4 秒；aapt2 显示 package/version/native-code 正确，apksigner v2/v3 通过。
7. `adb install -r` 成功；启动后应用自动解包新 rootfs（149 MB），新会话验证通过。

# 验收

- 新会话出现「已注入 DeepOne 核心规则 v1.4.4」。
- 提问搜索类问题，模型实际调用「联网搜索」（web_search）与「打开网页」（web_fetch），回答上证指数 3635.07（-0.12%）并给出来源。
- 安装包版本 `1.1.6 (12091837)`，lastUpdateTime 2026-12-09 19:12:13。

# 过程中的问题

- 首次远程启动命令写错路径（`runtime/build-runtime.sh` 相对 runtime 目录），立即失败，改正后成功，无副作用。
- 两个等待编译的后台循环 `pgrep -f "flutter_tools.snapshot build apk"` 会匹配自身命令行导致永不出循环，已 kill。这是我自己脚本的缺陷，不是编译卡住。
- 本地 `runtime/out/arm64-v8a` 在开工前只有空目录，产物全在服务器；本次已回传补齐。

# 交付物

- runtime 产物：`/Users/wangh/DeepOne/runtime/out/arm64-v8a/`、`/Users/wangh/DeepOne/runtime/out/manifest.json`
- APK：`/Users/wangh/DeepOne/app/build/app/outputs/flutter-apk/app-arm64-release.apk`
- 服务器备份：`/root/backups/DeepOne-runtime-out-20261209-1830`
