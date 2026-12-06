---
title: 删除 companion-adapt 与 pet-theme 技能并清理引用
description: 删除两个随包技能目录，清理运行时关键词规则、App 安装链、测试与工具中的引用，并核对残留
date: 2026-12-07
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, skills, companion, pets, 删除]
task: 删除 app/assets/skills/companion-adapt 与 pet-theme，清理相关引用
session: unknown
---

# 删除 companion-adapt / pet-theme 技能

## 派单

- 输入：两个技能目录、`runtime/bridge/deepone-core/skill-on-demand.mjs`、`runtime/bridge/dsh-go-bridge/cordis.patch.yml`。
- 输出：删除完成，确认没有其他地方引用。
- 范围：只删这两个技能目录及相关引用。优先级：准确 > 速度。

## 做法

1. 全仓 grep 两个技能名，区分代码/构建/测试/文档引用与临时目录名、schema 字符串。
2. 两个技能目录、两个技能测试、只服务已删技能的 `tooling/companion/sync-adapt-skill.mjs` 移入 `~/.Trash/rm-tmp-2026-12-07-*`。
3. `skill-on-demand.mjs` 删除两条关键词规则；测试改用自定义 `demo-skill` 规则，仍覆盖关键词注入、catalog skill、显式 `/name`、safe mode 四种情况。
4. App 安装链同步：pubspec 资源、`ui_skill.dart` 常量与 extra loaders、Kotlin `ManagedSkillRequest.names` 及其测试清单；把两个技能加入 `retiredSkillNames`，旧设备托管副本会在启动时清掉。
5. `skill_native_lifecycle_test.dart` 的通用夹具从 `petThemeSkillName` 换成仍存在的 `supportSkillName`。
6. 文档只改指向已删产物的陈述：pets.md 的两行、两份 live2d README 的 sync 工具行、companion-adapt.md 的完整模式/技能提及、contract 文档第 4 节加历史注记与 Dart 常量注释。

## 结果

- `runtime/tests/skill-on-demand.test.mjs`：3/3 通过。
- `cordis.patch.yml` 没有按技能名的配置，只有通用的 skill-on-demand 插件行，未改。
- 残留（非技能文件引用，未动）：`companionAdaptFullRequest` 与 `/companion-adapt` 手势仍在 `companion_adapt_contract.dart`，无生产调用方；`check-adapt-contract.dart` 仍在测它。schema 名 `dsh-go/companion-adapt-request` 为轻量/完整共用，保留。临时目录前缀 `companion-adapt`/`pet-theme-` 只是命名，保留。

## 反馈

无。
