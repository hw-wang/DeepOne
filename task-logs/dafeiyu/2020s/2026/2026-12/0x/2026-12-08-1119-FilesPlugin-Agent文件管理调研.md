---
title: FilesPlugin 与 Agent 文件管理调研
description: 调研是否需要增强 FilesPlugin 让用户通过 Agent 对话管理文件，核对现有文件工具、相册写入、输出目录与 Token 成本，给出最小增强方案
created: 2026-12-08 11:19
modified: 2026-12-08 11:19
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, FilesPlugin, Agent工具, 相册, Token]
task: 调研是否需要增强 FilesPlugin，支持用户通过 Agent 对话管理文件
session: unknown
---

# FilesPlugin 与 Agent 文件管理调研

## 派了什么活

R0 想让用户不打开本地文件浏览器，直接在 Agent 对话里管理文件，典型场景是「把上次生成的图导出到相册」；要求操作流畅、Token 少，不能导一张图花几百万 Token。调研现状、瓶颈、是否需要增强及实现路径。

## 怎么做

1. 读 `app/android/.../files/FilesPlugin.kt`、`media/MediaPlugin.kt`、`files/GuestFiles.kt`、`runtime/PhoneStorage.kt`，确认 FilesPlugin 是 Flutter MethodChannel，不是 Agent 插件；相册写入在 MediaPlugin，`saveImage` 走字节、`saveVideoFile` 走路径。
2. 查 Agent 工具来源：`runtime/bridge/dsh-go-bridge/cordis.patch.yml` 的 `dsh-tool-fs`/`dsh-tool-fs-search`、`runtime/bridge/deepone-core/tool-defer.mjs`、`app/android/.../phone/PhoneToolCatalog.kt`、`PhoneControl.kt`、`PhoneCore.kt`，确认 Agent 有 read/write/edit/glob/grep/bash，没有相册写入工具；手机 MCP server 在正常模式下即挂载，手机操控关闭时由 `PhoneCore.rejection` 拒绝。
3. 查输出目录：`GuestSetup.kt` 让 Agent 写 `/sdcard/Download/DSH-Go/`，`FilesPlugin.SUBDIR` 扫描 `Download/DeepOne`，`artifacts.dart` 的 `phoneOutputDir` 仍是 `DSH-Go`，`MediaPlugin.ALBUM` 仍是 `DSH Go`，确认是改名提交 `da3a27a20` 的遗留不一致。
4. 查 Token 依据：`task-logs/dafeiyu/.../2026-12-07-1658-Token消耗优化方案.md`（69 个工具 55,649 字符约 18K tokens；每步重发全部上下文，固定前缀约 22K tokens）与 `tool-defer.mjs`（当前 `defer: ['*']`，手机工具只留 catalog 行）。
5. 查 iOS/鸿蒙：iOS `DshPlugin.swift` 已有 `saveImage`（字节）与 `saveVideoFile`（路径）；鸿蒙不在本次 Android 范围。

## 结论

需要增强，但不是把 FilesPlugin 改造成 Agent 插件。最小改动是新增一个路径式 MCP 工具 `save_to_gallery`（支持批量），底层新增 `MediaPlugin.saveImageFile`、复用 `saveVideoFile`，路径统一走 `GuestFiles.resolve`；不传字节、不读文件内容。同时必须先修 Agent 产出目录与 `listOutputs` 扫描目录不一致的现存缺陷。`list_my_files` 不建议加，bash/glob 已覆盖。Token 上，工具被 defer，只多一条 catalog 行；主要收益是少 1–2 步，每少一步省一次上下文重发。

## 交付物

调研报告与实现建议通过子 Agent 回传正文交付，未另写报告文件。关键路径：`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/FilesPlugin.kt`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/media/MediaPlugin.kt`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/PhoneToolCatalog.kt`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/GuestSetup.kt`、`app/lib/state/artifacts.dart`。
