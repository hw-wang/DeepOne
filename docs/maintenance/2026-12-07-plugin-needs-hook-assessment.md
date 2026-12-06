---
title: auto-detect-plugin-needs hook 不移植到 DeepOne 的评估
description: 核对 DeepOne 的插件、技能与市场机制后判定不移植；记录三条前提为何在 DeepOne 都不成立、桥会丢 systemMessage、以及将来可考虑的条件
date: 2026-12-07
type: doc
status: active
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, hook, 插件, 移植, 评估]
related: [docs/maintenance/2026-12-07-context-mode-hook-port.md, runtime/bridge/deepone-core/hooks.json]
---

# 结论

**不移植。** 没有新增 hook 脚本，`runtime/bridge/deepone-core/hooks.json` 保持原样。

`auto-detect-plugin-needs.mjs` 做的事是：用户消息命中关键词 → 提醒模型「可以启用某个 plugin」并给出 `claude plugin enable <包名>`。它成立的前提是三个：存在一份能按关键词映射的能力插件目录、插件可以按需启用、启用这个动作模型在本轮会话里做得到。DeepOne 这三条都不成立，照搬只会注入一条模型无法执行的指令。

# 源 hook 的工作方式

- 读同目录的 `plugin-triggers.json`：13 个条目，插件名全部是 omni-dxj 自己的（`agent-ai-office@omni-dxj`、`agent-wh-doc-manipulate@omni-dxj` 等）。
- 用户输入 ≥3 字符才检测，小写包含匹配，一个插件命中一次。
- 命中后输出 `hookSpecificOutput.additionalContext`（给模型）和 `systemMessage`（给用户），内容是「检测到关键词，可能需要启用 X」加一组 `claude plugin enable` 命令。
- 读 stdin 失败、配置读不到、输入过短都静默 `exit 0`。

# DeepOne 的对应物（逐条核对）

| 维度 | Claude Code（源环境） | DeepOne（目标环境） | 证据 |
|---|---|---|---|
| 插件是什么 | 打包单位，可含 Agent、Skill、Command、Hook | DSH/Cordis npm 包，逻辑跑在引擎里；原生界面另由 `dshGo` 清单声明 | `docs/plugins/README.md`、`docs/plugins/capabilities.md` |
| 怎么启用 | `claude plugin enable <pkg>`，会话内可执行 | App 插件管理器或市场安装，用户操作；本地包用 `dsh plugin --profile web add <目录>`，由写插件的技能指导 | `app/assets/skills/dsh-go-plugin/SKILL.md` |
| 有没有能力目录 | `.claude-plugin/marketplace.json` + 已注册 plugin 列表 | 市场正式收录 5 个：`@ccch1mneyyy/dsh-media`、`@liustack/modlens`、`@liustack/modsearch`、`@xmanrui/dsh-im`、`dsh-context`；`dsh-univer-office` 只是候选，因包体 195 MB 超 50 MiB 上限被拒 | `market/plugins/`、`market/candidates/README.md` |
| 办公类能力 | 靠 `agent-ai-office` 等插件提供，默认关闭 | 随基础包 `@deepseek-ai/dsh-skill-office` 提供（Word / PowerPoint / Excel 工作流与 LibreOffice Kit），属于 `dsh-base`，不是可开关的插件 | `app/test/plugin_config/fixtures/plugin_bundles_r14.json` 的 `skill-office` 行 |
| 技能怎么给模型 | 启用插件后随插件加载 | `SKILL.md` 由引擎索引，带 `description` / `whenToUse`，模型按需读全文；出现在 `/` 菜单与技能页 | `docs/plugins/native-for-free.md`、`docs/design/phone-skills.md` §1 |

# 三条前提为什么不成立

1. **关键词表映射不到东西。** 源配置里占比最大的是文档处理（doc/docx/xls/pdf/ppt）。在 DeepOne，这块是 `dsh-skill-office`，随基础包常开，没有「启用」这一步；市场里也没有可替代的办公插件。剩下的关键词（生图、搜索、IM）虽然对应市场插件，但模型无法确认是否已装，也没有安装入口。
2. **模型没有启用命令。** Claude Code 的 `claude plugin enable` 在 DeepOne 没有对应工具。市场安装是用户在 App 里点的；插件的装载/更新受引擎重启与 HMR 前置条件约束（见 `docs/maintenance/plugin-update-hmr-precondition.md`）。模型能做的只有写本地 dsh-go 原生插件后再 `dsh plugin add`，以及官方技能里的 `plugin_manager → install_bundle`——都是「作者路径」，不是「启用已有能力」。
3. **提醒用户的那一半会被桥丢掉。** `@deepseek-ai/dsh-hooks-claude-code@0.2.2-rc.1` 对 `systemMessage` 的处理是记一条警告后忽略（`lib/index.js`：「hook emitted a systemMessage, which is not yet surfaced (ignored)」），只有 `additionalContext` 会作为一条 user 消息进入上下文。源 hook 的输出里，给用户看的那份等于没有。

# 如果照搬会发生什么

- 用户说「把这份 docx 转成 md」→ hook 命中 `docx`，注入「可能需要启用 agent-ai-office@omni-dxj」+ `claude plugin enable agent-ai-office@omni-dxj`。
- 模型照做就会调用一个不存在的命令，或编一个 DeepOne 里不存在的插件名；不照做则这条注入是纯噪声，每轮还多一个 node 进程。
- 用户看不到任何提示（`systemMessage` 被丢），等于只有模型的上下文被污染。

# 将来若要复刻，需要先有什么

- DeepOne 有一份**模型可读的能力目录**（名称、用途、关键词），并且
- 有一个**模型可执行的启用动作**（工具或命令），或明确的「建议用户去市场安装 X」的产品通道；
- 在这种情况下，UserPromptSubmit 桥接是可用的：桥支持该事件，`additionalContext` 会以 user 消息注入。脚本只需保留关键词匹配部分，去掉 `systemMessage`。
- 现阶段更合适的落点是 App 的推荐位（`@deepseek-ai/dsh-client-ui-creation-recommendations`），而不是 hook：推荐是给用户看的，安装也是用户点的。

# 验证与未验证

已核对（只读）：

- 源 hook 与 `plugin-triggers.json` 全文。
- `hooks.json` 现状：`UserPromptSubmit` 为空数组，只有一条 `PreToolUse`。
- 桥的事件列表含 `UserPromptSubmit`，其输出只消费 `additionalContext`。
- 市场正式条目与候选条目、`skill-office` 在基础包中的位置、技能的面世方式。
- 未运行任何 hook（本任务无改动），未在真实 DSH 会话中验证。

# 产物

- 本报告：`docs/maintenance/2026-12-07-plugin-needs-hook-assessment.md`
- 未新增脚本；未修改 `hooks.json`。
