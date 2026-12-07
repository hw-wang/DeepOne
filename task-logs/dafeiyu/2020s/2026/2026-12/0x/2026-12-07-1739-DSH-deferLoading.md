---
title: 在 DSH 实现 defer_loading：低频工具 schema 按需加载
description: 新增 deepone-core-tool-defer 插件，把核心工具之外的 schema 标记为 deferLoading，用 load_tools + tool-addition 按需加载；给出接线位置、测试与验收方法
created: 2026-12-07 17:39
modified: 2026-12-07 17:39
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, DSH, deferLoading, token, deepseek]
task: 在 DSH 里实现 defer_loading，让工具 schema 按需加载
session: 2026-12-07 大肥鱼
---

# 派了什么活

在 DSH 运行时实现 defer_loading：把低频工具（phone 17 个、context 部分工具）标记为 `deferLoading: true`，默认不下发 schema，模型需要时加载；验收要求核心工具约 10 个、低频工具可按需加载，并给出修改位置与验证方法。

# 怎么做

1. 查清端到端已有能力：`dsh-tools` 的 `register`/`projectToolSchema` 保留 `deferLoading`（`lib/index.js:448/479`）；`dsh-system-prompt` 组装保留；`dsh-llm` 的 `projectToolUpdates` 只在“有 toolUpdate 的路由”上保留 deferral，并在 `tool-addition` 的首次保留添加后激活；`dsh-llm-deepseek` 采用 Messages 协议，`serialize` 写 `defer_loading: true`（`lib/index.js:1787`）；`dsh-agent-loop` 的 `buildRequest` 只在工具名新增时发 `tool-addition`（`lib/index.js:1160-1180`）。
2. 结论：DSH 没有部署侧开关。`dsh-mcp-client`/各工具包注册时不带 defer，且没有配置项；改 vendor 需新增 patch 并重算 pin 链（mcp-client 的 index.js 已有 7 个补丁、OHOS 补丁叠在其后，加共享补丁会同时改两套 target 的 before pin），成本高且易错。
3. 改为“不补 vendor、用作用域影子”的方案：新增根插件 `runtime/bridge/deepone-core/tool-defer.mjs`。在 `agent/created` 及 `tools/change`（微任务防抖，等 MCP 整批 tools/list 落完）时，遍历 `tools.view(agent)`（已合并全局层与预设的祖先 generation 层），为匹配的工具在 agent 作用域挂一个 `deferLoading: true` 的影子定义；作用域注册会遮蔽同名的全局/预设工具。`restrict` 仍然优先：当前视图中不可见的工具不挂影子（诊断预设 `allow: []` 不会被复活）。preset 在首轮前被重绑时，靠 `agentPresets.composedPreset` 检测并重建影子，避免调用已销毁 generation 的闭包。
4. 插件注册全局 `load_tools` 元工具：按名校验后，向 session 追加一条 `developer/message`，内容是引用当前 `request/header` 的 `tool-addition` 块（`turn`/`step`/`headerSeq` 从 session 事件里取）。`projectToolUpdates` 会保留该添加（延迟工具不在 `offered` 集合），适配器把它序列化成 system `tool_addition`，下一步开始可用。加载状态按 agent 记录，并从 `Session.toolHistory()` 初始化，重启后不会重复列出。
5. 系统提示新增 `deepone:deferred-tools` 目录段（order 3050），列出未加载的延迟工具名与首句描述；`load_tools` 永远不被延迟。
6. 接线：在 `runtime/bridge/dsh-go-bridge/cordis.patch.yml` 的 shared rows 增加 `deepone-core-tool-defer` 行，配置 `defer: ['*']` + `keep: [ask_user_question, bash, edit, glob, grep, pwsh, read, skill, todo_write, web_fetch, web_search, write]`；插件文件随 `--deepone-core` 落到 `/opt/dsh-app/deepone-core/tool-defer.mjs`（已用构建出的 rootfs tar 核对路径）。本地 overlay 与 profile 共用该行，profile 主机没有文件时由 existsSync 守卫禁用。

# 完成/阻塞

完成。代码与接线已改；三组测试全绿（13 + 5 + 3）。未做真机/真 API 联调：设备上的 DeepSeek 调用与 token 计量需在装好的运行时上验证。

# 交付物

- `runtime/bridge/deepone-core/tool-defer.mjs`（新插件）
- `runtime/bridge/dsh-go-bridge/cordis.patch.yml`（shared rows 新增一行）
- `runtime/tests/tool-defer.test.mjs`（13 个单元测试）
- `runtime/tests/tool-defer-registry.test.mjs`（5 个真实 registry 测试，需 DSH_PREFIX）
- `runtime/tests/tool-defer-projection.test.mjs`（3 个真实 Session + projectToolUpdates 测试，需 DSH_PREFIX）

# 备注

- `request/header.tools` 的条数不会从 69 降到 10：defer_loading 的定义仍留在 tools 数组里，只是带 `defer_loading: true`，DeepSeek 会把它排除在 prompt 之外。要核对的是“`defer_loading !== true` 的工具数”与 usage 的输入 token。
- 用 69 工具的真实日志估算：全部 schema 53.1K 字符；核心 11 个 9.3K；延迟 58 个 43.8K；目录段 4.6K。模型侧约 14K 字符，约为原来的 27%。
- 已存在的 `deepone-core-skill-on-demand` 行路径 `/opt/dsh-app/skill-on-demand.mjs` 与实际落盘 `/opt/dsh-app/deepone-core/skill-on-demand.mjs` 不一致（既有问题，未改）。
