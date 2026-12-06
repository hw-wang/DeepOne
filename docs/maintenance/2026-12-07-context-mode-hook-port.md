---
title: Context Mode 大文件读拦截 hook 移植到 DeepOne
description: 把 omni-dxj 的 auto-index-large-files.mjs 改写成 DSH hooks bridge 的 PreToolUse 命令 hook，记录 I/O 契约、阈值、Android 路径处理、部署前提与未验证项
date: 2026-12-07
type: doc
status: active
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, context-mode, hook, 移植]
related: [runtime/bridge/deepone-core/pre-tool-use-index.mjs, runtime/bridge/deepone-core/hooks.json]
---

# 来源与产物

| 项 | 路径 |
|---|---|
| 源 hook（Claude Code） | `omni-dxj/.claude/hooks/auto-index-large-files.mjs` |
| 目标 hook（DSH 命令 hook） | `runtime/bridge/deepone-core/pre-tool-use-index.mjs` |
| 目标配置 | `runtime/bridge/deepone-core/hooks.json` |
| 事件格式依据 | `@deepseek-ai/dsh-hooks-claude-code@0.2.2-rc.1`（从本机 npm 缓存解包核对） |

源 hook 的判定逻辑原样保留：整份读取一个大文件时拦下，提示先建索引再检索。差异在于输入输出的形状——Claude Code 的 hook 函数返回对象，DSH 的 hooks bridge 用 stdin/stdout 的命令契约。

# I/O 契约

## 输入（stdin，一行 JSON）

桥在 `tools/pre-execute` 触发，payload 为 Claude Code 形状：

```json
{
  "session_id": "...",
  "transcript_path": "",
  "hook_event_name": "PreToolUse",
  "cwd": "/root/workspace/project",
  "tool_name": "read",
  "tool_input": { "file_path": "docs/x.md", "offset": 1, "limit": 50 },
  "tool_use_id": "..."
}
```

DSH 的读工具名是小写 `read`；为兼容 `Read` 也接受大写。`tool_input` 用 `file_path`，分段读用 `offset` / `limit`（与 DSH `read` 工具一致）。

## 输出（stdout，JSON）

```json
{
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "deny",
    "permissionDecisionReason": "…"
  }
}
```

`@deepseek-ai/dsh-hook-protocol` 的 codec 在 exit 0 解析该 JSON，`permissionDecision: deny` 映射为 `{ kind: "deny", reason }`，reason 原样给模型看。放行时不输出、exit 0。

# 阈值与跳过

| 规则（按顺序匹配，先中即用） | 阈值 | 字节 |
|---|---|---|
| `README.md` | 2KB | 2048 |
| `settings.json` 且路径含 `.claude` | 1KB | 1024 |
| 其他 `.json` | 10KB | 10240 |
| 其他 `.md` | 5KB | 5120 |

与源 hook 完全一致。以下路径直接放行：含 `node_modules`、`_archives`、`.Trash` 的路径；带 `offset` / `limit` 的分段读；文件不存在；非 `read` 工具；任何异常（fail open）。

摘要取文件前 20 行（最多读 8KB），行为与源 hook 相同。

# 提示内容与 Context Mode 调用

deny 的 reason 里给了三条正确调用（工具名按 DSH MCP 命名 `mcp__<server>__<tool>`）：

```text
mcp__context__ctx_index({ path: "<文件>", source: "<标签>" })
mcp__context__ctx_search({ queries: ["要找的内容"], source: "<标签>" })
mcp__context__ctx_execute({ language: "shell", code: "head -50 \"<文件>\"" })
```

- `source` 标签沿源 hook 的写法：去掉开头 `./`，`/` 替换为 `" / "`；`ctx_index` 与 `ctx_search` 用同一个标签，检索才能按 source 过滤。
- 源 hook 写的是 `ctx_search({ query, scope })`，与当前 Context Mode 服务器的 schema 不符（`queries` 是必填数组，`scope` 只接受 `session|worktree|project`），已按实际 schema 改正。
- 提示里保留了 `read` 带 `offset` / `limit` 的后路：即使 Context Mode 没连上，模型也不会被完全堵死。

# Android 路径处理

payload 的 `cwd` 是会话工作目录。脚本按以下顺序找真实文件：

1. `file_path` 是绝对路径 → 直接用（PRoot 下即 guest 路径 `/root/workspace/...`）。
2. 相对路径 → 先拼 payload 的 `cwd`。
3. 再拼 `$DSH_GO_RUNTIME_ROOT/root/workspace/<file>`（Direct 模式）。
4. 最后 `join('/root/workspace', file)`。

stat、读摘要用解析后的真实路径；提示里回给模型的仍是模型自己写的路径（若两者不同，二者都列出），保证后续 `ctx_index` 用同一个拼写。

# hooks.json

```json
"PreToolUse": [
  {
    "matcher": "read|Read",
    "hooks": [
      {
        "type": "command",
        "command": "node \"${CLAUDE_PLUGIN_ROOT}/pre-tool-use-index.mjs\"",
        "timeout": 5
      }
    ]
  }
]
```

- matcher 方言为 Claude：`read|Read` 是管道分隔的字面量，精确匹配两个工具名，不会被当成正则。
- 桥不支持 `args` 字段，脚本路径必须写在 `command` 字符串里。
- `${CLAUDE_PLUGIN_ROOT}` 在配置解析时替换。**部署前提**：挂载 bridge 时必须给 `pluginRoot` 指向放这两个文件的已部署目录；不配则 token 原样保留，命令找不到脚本（桥会记一条警告，然后不拦截）。

# 部署现状与验证

已做：

- `node pre-tool-use-index.mjs` 用构造 payload 跑过 10 个用例：大 README / 小 md / 分段读 / node_modules / `.claude/settings.json` 2KB / 其他 json 20KB / md 6KB / 文件不存在 / 非 read 工具 / 非法 JSON。判定与预期一致，放行时 stdout 为空且 exit 0。
- `hooks.json` 结构按桥的 `parseClaudeCodeConfig` 逐条核对：7 个事件全部为数组，1 个 command hook，字段类型正确。

未做 / 未验证：

- 没有在真实 DSH 会话里跑过（需要在设备或本地 DSH 宿主挂载 `dsh-hooks-claude-code`，设置 `configPath` 与 `pluginRoot`）。
- `runtime/bridge/deepone-core/` 未出现在 `runtime/build-runtime.sh` 的打包清单里（当前只有 `meow-memory`、`context-mode`、`omni-context`），所以这个 hook 目前不会随 rootfs 上机；`configPath` 的挂载配置也还没有落在仓库里。

# 与 omni-context/read-guard.mjs 的关系（需决策）

`runtime/bridge/omni-context/read-guard.mjs` 已经把同一条规则实现成原生 DSH 插件（`tools/pre-execute`，不在 `tools/pre-execute` 挂载配置里重复），并且：

- 已经进了 `build-runtime.sh` 的输入哈希与打包清单；
- 有 `runtime/tests/omni-context-read-guard.test.mjs` 单测；
- Context Mode 工具没连上时 fail open（命令 hook 无法查询工具注册表，做不到这一点）。

两者同时生效时，同一个大文件读会被重复拦一次（deny 幂等，但多一次进程与一次 hook 日志）。建议二选一：产品路径用原生插件，hooks bridge 这条仅作为 Claude Code 配置兼容性的样例保留，或者在挂载 `hooks-claude-code` 时不启用它。这条不在本任务范围内，交给派单方决定。
