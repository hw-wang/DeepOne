---
title: Context Mode PostToolUse 在 DSH 的落地：根因与原生插件
description: 查清 DSH 里大工具结果未被 Context Mode 索引+截断的根因，新增 tools/post-execute 原生插件并接入 rtbuild，记录验证方法与未验证项
created: 2026-12-07 17:26
modified: 2026-12-07 17:33
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, DSH, context-mode, PostToolUse, token]
task: 把 Context Mode 的 PostToolUse 行为移植到 DSH 并让它生效
session: 2026-12-07-DeepOne-omni-context
---

# 派单

任务：把 Claude Code 的 Context Mode PostToolUse 移植到 DSH，大工具结果（web_fetch/bash/grep）自动索引 + 截断 + 可 ctx_search 检索。中途派单方修正方向：先在 DeepOne 现有实现里找「为什么 PostToolUse hook 没生效」，修配置或挂载。

# 查到的根因

1. `runtime/bridge/omni-context/` 只有 `read-guard.mjs`（`tools/pre-execute`，拦整份大文件 read）。没有任何 `tools/post-execute` 的索引实现。
2. `runtime/bridge/deepone-core/hooks.json` 的 PostToolUse 只匹配 `write|edit|multiedit|apply_patch`，跑的是密钥/危险代码扫描，不做索引，且只给 `additionalContext`。
3. 全仓库没有挂载 `@deepseek-ai/dsh-hooks-claude-code`：`rtbuild.py` 生成的 cordis patch 里没有这一行，`hooks.json` 是死配置；即便挂上，桥对 PostToolUse 只支持 `deny`（转 block）与 `additionalContext`，`updatedToolOutput` 被忽略（桥源码 0.2.2-rc.1 `lib/index.js` 的 post-execute 分支），无法替换工具结果。
4. 上游 `hook.mjs` 没有随镜像发布（`runtime/context-mode/NOTICE.txt` 写明 hooks/CLI 不 ship），所以上游 PostToolUse 在 DSH 里根本不存在。
5. 实际兜底的是 DSH 自带的 `dsh-spill-policy`（约 50KB、注册为 prepend），不是 Context Mode。

结论：不是「已有 hook 挂错」，而是「Context Mode 的 PostToolUse 从未移植」；因桥的能力边界，这条路只能走原生插件。

# 做了什么

- 新增 `runtime/bridge/omni-context/tool-result-index.mjs`：`tools/post-execute` 原生插件。
  - 触发：`bash/web_fetch/web_search/grep/glob/read/fetch/shell/exec` 与非 context 的 `mcp__*`；结果 > `CTX_REPLACE_TRIGGER_BYTES`（默认 4096，与上游同值）；错误结果、图片、带 offset/limit 的 read、嵌套 PTC 调用一律放行。
  - 索引：调 `mcp__context__ctx_index({content, source})` 存全文，source 标签为 `工具: 目标#callId前12位`（唯一，可按 source 精确检索）。
  - 替换：只保留与调用目标词元匹配的行（无匹配则取头部 20 行），上限 1200B；附 `[context-mode] The full output (N B) is stored as "<label>"; ... ctx_search({queries:[...], source:"<label>"}) ...`，有 spillStore 时再附全文路径。
  - grep/glob 从 `result.value` 的完整列表索引，避免只索引被 render 截断的样例；这会让工具自己的溢出提示让位，但完整列表已进 FTS。
  - 失败开放：无 ctx 工具、索引失败/超时（10s）、任何异常都原样放行。
- `runtime/lib/rtbuild.py`：在 `with_context` 分支新增 `dsh-app-omni-context-result-index` 行，指向 `/opt/dsh-app/omni-context/tool-result-index.mjs`；已用 `overlay_entries(with_context=True)` 渲染核对。
- 新增 `runtime/tests/omni-context-result-index.test.mjs`：12 个用例（59KB 替换、全文进索引、spill 路径、匹配行、小结果、错误、无工具、索引失败、分段 read、ctx_* 不递归、grep 全量、图片、附加上下文保留）。

# 验证

- `node --test runtime/tests/omni-context-result-index.test.mjs runtime/tests/omni-context-read-guard.test.mjs`：21/21 通过。
- 对 vendored 2.2.1 server 做真机外验证（临时脚本 `/tmp/cm-check/drive.mjs`，不进库）：`ctx_index({content: ~250KB, source:"bash: fixture#call-1"})` 返回 11 chunks；`ctx_search({queries:["NEEDLE 央行增持黄金"], source: 同一标签})` 命中第 2200 行。
- `rtbuild.overlay_entries(with_context=True)` 渲染出的 patch 含新行，路径为 `/opt/dsh-app/omni-context/tool-result-index.mjs`。

# 未验证 / 边界

- 本机没有 DSH 运行时（无 `DSH_PREFIX`），未在真实会话跑过；「post-execute 里再调 `ctx.tools.execute`」依据 0.2.2-rc.1 `dsh-tools/lib/pipeline.js`（无按 agent 的批次锁）与现有测试的同类调用判断，未实跑。
- 需重打 rootfs 才生效（插件烘焙进 `/opt/dsh-app`）。
- `deepone-core/hooks.json` 的 PostToolUse 安全扫描仍不会跑（桥未挂载）；与本单无关，未动。

# 补充 hook（auto-index-large-files.mjs）的核对

派单方补充要求把 `omni-dxj/.claude/hooks/auto-index-large-files.mjs` 一起放好、一起生效。结论：它已经在 DSH 里以原生插件 `runtime/bridge/omni-context/read-guard.mjs` 存在，并在 `rtbuild.py` 的 `with_context` 分支挂载（`dsh-app-omni-context-read-guard`）。不需要再拷一份命令 hook：命令 hook 需要未挂载的 `dsh-hooks-claude-code`，且会与原生守卫重复拦截。

逐条比对（用脚本同时驱动两个实现，fixture 同名覆盖的坑修正后）：
- README 3KB/1KB、`.claude/settings.json` 2KB/0.5KB、json 11KB/9KB、md 6KB/4KB、node_modules/_archives/.Trash、txt 64KB、不存在文件：13/13 判定一致。
- 唯一差异是刻意的：源 hook 连带 offset/limit 的 Read 也拦，DSH 版放行（分段读是官方后路）。
- 源 hook 的提示写 `ctx_search({ query, scope: <文件名> })`，当前 2.2.1 schema 会拒（`queries` 必须是数组，`scope` 只收 session/worktree/project）；read-guard 已改成合法调用。
- 这两点差异已写进 read-guard 头注释。

# 反馈

无（本轮未收到派单方对结果的反馈）。
