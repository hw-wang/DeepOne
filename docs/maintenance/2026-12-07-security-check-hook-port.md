---
title: 安全扫描 hook 移植到 DeepOne
description: 把 omni-dxj 的 auto-security-check.mjs 改写成 DSH hooks bridge 的 PostToolUse 命令 hook，记录适配点、Android 适用性、验证用例与部署现状
date: 2026-12-07
type: doc
status: active
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, security, hook, 移植]
related: [runtime/bridge/deepone-core/post-tool-use-security.mjs, runtime/bridge/deepone-core/hooks.json, docs/maintenance/2026-12-07-context-mode-hook-port.md]
---

# 来源与产物

| 项 | 路径 |
|---|---|
| 源 hook（Claude Code） | `omni-dxj/.claude/hooks/auto-security-check.mjs` |
| 目标 hook（DSH 命令 hook） | `runtime/bridge/deepone-core/post-tool-use-security.mjs` |
| 目标配置 | `runtime/bridge/deepone-core/hooks.json` |
| 事件格式依据 | `@deepseek-ai/dsh-hook-protocol@0.2.2-rc.1`、`@deepseek-ai/dsh-hooks-claude-code@0.2.2-rc.1`（从本机 npm 缓存解包核对，版本与 `runtime/locks/dsh-0.2.2-rc.1` 一致） |

规则本身原样保留：两组正则、每条规则最多 3 行命中、命中行截 120 字、跳过二进制与依赖/回收站目录、任何异常静默放行。差异全部在事件契约、工具名、路径与输出通道上。

# 是否适合 DeepOne

结论：适合。移植后已在本机用构造 payload 跑通（见「验证」）。

支持理由：

- 纯 `fs` + 正则，不依赖桌面特性（无常驻服务、无 GUI、无端口、无外部命令），Android 上只多一个短命 node 进程。
- 事件点 `PostToolUse` 桥已实现，`tools/post-execute` 在手机运行时同样触发。
- 与已在仓库里的 `pre-tool-use-index.mjs` 同构，路径解析、失败放行的做法直接复用。

以下三点是按手机环境做的取舍，已在脚本里实现：

1. **单文件扫描上限 1MB**。源 hook 没有上限；手机上模型写一个生成文件（日志、bundle）后每次都整份读会白白耗电，超过 1MB 直接跳过。
2. **`apply_patch` 一并覆盖**。DSH 没有 `MultiEdit`，但有 `apply_patch`，一次改多个文件；脚本从 patch 头（`*** Update File:` / `*** Add File:` / `*** Move to:`）取路径逐个扫描。删除的文件不扫。
3. **只扫描指定工具的 post 事件**。源 hook 不校验工具名，只看 `tool_input.file_path`；这里按工具名 gate，避免任何恰好带 `file_path` 的读/查询工具被误扫。

没有发现桌面依赖，所以不存在“不适合、不强行移植”的情况。

# I/O 契约

## 输入（stdin，一行 JSON）

桥在 `tools/post-execute` 触发，payload 为 Claude Code 形状：

```json
{
  "session_id": "...",
  "transcript_path": "",
  "hook_event_name": "PostToolUse",
  "cwd": "/root/workspace/project",
  "tool_name": "edit",
  "tool_input": { "file_path": "src/a.go", "old_string": "a", "new_string": "b" },
  "tool_use_id": "...",
  "tool_response": "..."
}
```

DSH 的写工具参数（从 `runtime/tests/ohos/workspace-*-entry.mjs` 核对）：

| 工具 | 关键参数 |
|---|---|
| `write` | `file_path`, `content` |
| `edit` | `file_path`, `old_string`, `new_string`, `replace_all` |
| `apply_patch` | `input`（patch 文本） |

## 输出（stdout，JSON）

```json
{
  "hookSpecificOutput": {
    "hookEventName": "PostToolUse",
    "additionalContext": "⚠️ 安全警告 [a.js]：\n- 疑似明文密钥赋值（hardcoded-secret）：\n    api_key = \"...\""
  }
}
```

无命中、工具不覆盖、事件不对、文件读不到、JSON 非法、内部异常：stdout 为空，exit 0。

# 输出通道的改动（关键差异）

源 hook 用 `hookSpecificOutput.systemMessage` 把提示给用户。桥对 `systemMessage` 的处理是：

```js
if (output.systemMessage !== void 0) ctx.logger.warn(`hooks-claude-code: ${point} hook emitted a systemMessage, which is not yet surfaced (ignored)`);
```

即只写日志、不呈现给任何人。照搬会导致 hook 静默无效。

桥在 `PostToolUse` 上真正支持的两条路：

| 输出 | 桥的行为 | 采用 |
|---|---|---|
| `hookSpecificOutput.additionalContext` | 作为一条 user 消息注入模型上下文，工具结果保持原样 | 是 |
| 顶层 `decision: "block"` + `reason` | 映射为 `kind: "block"`，`feedback` 替换工具结果 | 否 |

不选 `block` 的原因：工具已经执行成功，block 的 feedback 会让模型以为这次写入失败；源 hook 的语义也是“提示但不阻断”。`additionalContext` 与之一致：模型在下一步看到警告，可以决定回滚或告知用户，工具结果不受影响。

# Android 路径处理

与 `pre-tool-use-index.mjs` 相同的解析顺序：

1. `file_path` 是绝对路径 → 直接用（PRoot 下即 guest 路径 `/root/workspace/...`）。
2. 相对路径 → 先拼 payload 的 `cwd`（桥把 cwd 设为会话工作目录）。
3. 再拼 `$DSH_GO_RUNTIME_ROOT/root/workspace/<file>`（Direct 模式）。
4. 最后 `join('/root/workspace', file)`。

提示里回给模型的是模型自己写的路径（`basename` 用于标题），不会因为解析到另一个拼写而改变。

# hooks.json

```json
"PostToolUse": [
  {
    "matcher": "write|Write|edit|Edit|multiedit|MultiEdit|apply_patch|ApplyPatch",
    "hooks": [
      {
        "type": "command",
        "command": "node \"${CLAUDE_PLUGIN_ROOT}/post-tool-use-security.mjs\"",
        "timeout": 10
      }
    ]
  }
]
```

- matcher 为 Claude 方言字面量（`[A-Za-z0-9_|]+`），管道分隔精确匹配，不会被当成正则。
- `timeout` 单位是秒，10 秒是给手机上扫描留的余量（1MB 上限下实测毫秒级）。
- 与 PreToolUse 一样依赖挂载配置的 `pluginRoot` 指向已部署的 `deepone-core` 目录。

# 验证

已做（本机 macOS，`node post-tool-use-security.mjs` 喂构造 payload）：

| 用例 | 预期 | 结果 |
|---|---|---|
| `write` 含 `api_key = "..."` | 报 `hardcoded-secret` | PASS |
| `write` 干净 js | 静默 | PASS |
| `edit` go `InsecureSkipVerify: true` | 报 `tls-disabled` | PASS |
| `edit` js `exec(` | 报 `node-exec-injection` | PASS |
| 相对路径 + payload `cwd` | 命中并报出 | PASS |
| `apply_patch` 两个文件，一个含密钥 | 只报含密钥的那个 | PASS |
| `apply_patch` `*** Add File:` | 命中 | PASS |
| `read` 工具 | 静默 | PASS |
| 事件名不是 PostToolUse | 静默 | PASS |
| 文件不存在 | 静默 | PASS |
| `node_modules/` 下 | 静默 | PASS |
| 含 NUL 的二进制 | 静默 | PASS |
| 超过 1MB | 静默 | PASS |
| 非法 JSON / 空 stdin / 无 file_path | 静默 | PASS |

16/16 通过，全部 exit 0。`hooks.json` 用 `JSON.parse` 校验通过，字段按 `parseClaudeCodeConfig` 的类型要求核对（每个事件为数组、hook 为 command、matcher 合法）。

未做 / 未验证：

- 没有在真实 DSH 会话或设备上跑过；需要在宿主挂载 `dsh-hooks-claude-code` 并正确配置 `configPath` 与 `pluginRoot`。
- 桥的 `additionalContext` 在 UI 上如何呈现未实测（从桥源码看是作为 user 消息进入上下文）。
- `runtime/bridge/deepone-core/` 目前不在 `runtime/build-runtime.sh` 的打包清单里（与 context-mode 移植报告记录的状态相同），所以这组 hook 还不会随 rootfs 上机。

# 待决策（不属于本任务）

1. **命令 hook 还是原生插件**：`runtime/bridge/omni-context/read-guard.mjs` 已示范原生 DSH 插件路径（进打包清单、有单测）。安全扫描若要产品化，同样建议做成原生插件；本份 bridge hook 可留作 Claude Code 配置兼容样例。
2. **Dart/Flutter 规则**：源规则只覆盖 go/js/ts/py，DeepOne 主体是 Dart，`tls-disabled` 之类的检测对 Dart 代码无效。是否补 Dart 规则由派单方决定；本次未加，保持移植的保真度。
3. **`_archives` 跳过**：源 hook 只跳过 `node_modules`、`.git`、`.Trash`；本移植额外沿用了 `pre-tool-use-index.mjs` 的 `_archives` 跳过。若要求与源完全一致，删掉 `_archives` 一项即可。
