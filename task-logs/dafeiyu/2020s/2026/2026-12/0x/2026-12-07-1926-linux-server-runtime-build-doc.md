---
title: 编写 Linux 服务器构建 runtime 操作文档
description: 把服务器同步、构建、回传、验证的流程写成 server/README.md，供所有人反复查阅
created: 2026-12-07 19:26
modified: 2026-12-07 19:38
date: 2026-12-07
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [runtime, build, linux, server, docs]
task: 编写 Linux 服务器构建 runtime 的操作文档
session: 2026-12-07
---

# 任务

写 `/Users/wangh/DeepOne/server/README.md`，说明在 Linux 服务器上构建 runtime 的完整流程。

## 做法

1. 读上次同步记录（2026-12-07-0405-sync-runtime-to-server.md），取服务器地址、密钥、路径、rsync 排除项和 `/root/DeepOne` 曾被删除的事实。
2. 读 `runtime/build-runtime.sh` 头部注释与依赖检查（第 99 行 `curl sha256sum python3 tar xz`、第 206 行 `gpgv`），按脚本实际行为校正产物路径与 ABI 名称（`x86_64`、`arm64-v8a`）。
3. 确认 `runtime/out/` 在 `.gitignore` 中、`server/` 目录原本不存在，新建之。
4. 按派单给定结构写 README，补上派单未列的落地细节：主机工具预检命令、`COMPRESS`/`RUNTIME_LAYERS` 变量、产物清单、双端哈希对比验证。
5. 磁盘需求按"建议预留 ≥ 10 GB"写成建议值，未编造实测数字。
6. 未执行任何 ssh/rsync/build 操作。

## 结果

- 完成：`/Users/wangh/DeepOne/server/README.md`（type: readme，status: active）。
- 结构：范围（runtime 在服务器 / APK 在本地）/ 为什么需要 Linux 服务器 / 服务器信息 / 五步操作 / 常见问题 / 相关文件。

## 异常

- 无。

## 反馈（本轮，R0）

R0 指出初稿定位不对：读起来像"DeepOne Build 要连服务器"，而实际只有 runtime 构建需要 Linux，APK 构建在本地 macOS，两者是分开的两步。

改法：

1. 开头加「一、范围」表格（runtime 用服务器 / APK 用本地），并用一行流程箭头写明先后。
2. 「为什么需要 Linux 服务器」限定为 runtime 的理由，不再带货 app/Gradle 的语境。
3. 回传步骤明确"服务器这一步就结束了"，验证后提示再去本地跑 `tooling/build-apk.sh`。
4. 常见问题加一条"APK 构建出错与服务器无关"，防止回头连服务器排查。
5. 依据 `tooling/build-apk.sh` 与 `build.gradle.kts` 第 104–109 行重写 APK 侧表述，未编造命令。
