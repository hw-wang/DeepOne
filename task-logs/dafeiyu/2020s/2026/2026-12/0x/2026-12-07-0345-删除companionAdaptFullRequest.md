---
title: 删除 companionAdaptFullRequest 与 /companion-adapt 手势
description: 移除只服务已删完整模式技能的请求构造 API，保留轻量模式共用的 schema，并验证纯 Dart 契约
date: 2026-12-07
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, companion, 删除, Dart]
task: 删除 companionAdaptFullRequest、/companion-adapt 手势及对应测试工具
session: unknown
---

# 删除 companionAdaptFullRequest

## 派单

- 补充任务：删 `companionAdaptFullRequest` 和 `/companion-adapt` 手势；删「测试这些 API 的工具」；schema 只有完整模式用就删。
- 验收：删完没有编译错误。

## 做法

1. `companion_adapt_contract.dart` 删除 `companionAdaptFullRequest` 及其文档注释。
2. 核查 schema：`companionAdaptInput` 的 `dsh-go/companion-adapt-request` 被轻量模式 `companionAdaptAsk → companionAdaptRequest` 使用，保留。
3. `tooling/companion/check-adapt-contract.dart` 不是只测这两个 API 的工具：它测 `companionAdaptInput`、`companionAdapterCheck` 等轻量模式契约 24 项。没有删整个文件，只删除 `companionAdaptFullRequest` 断言并把测试名改为 `light request envelope`。
4. 文档同步：companion-adapt-contract.md 的 API 说明与第 4 节历史描述去掉 `companionAdaptFullRequest`。
5. 验证：`dart tooling/companion/check-adapt-contract.dart` 24/24 通过；`dart analyze` 两个文件 No issues found。

## 结果

- `/companion-adapt` 手势与 `companionAdaptFullRequest` 在代码中已无残留。
- 保留 `check-adapt-contract.dart`（与原指令不同，原因见上：它是轻量模式契约的自测工具）。

## 反馈

无。
