---
title: 把 deepone-core 打进 rootfs
description: build-runtime.sh 加入 deepone-core 打包清单与 inputs_sha，rtbuild.py 将目录落到 /opt/dsh-app/deepone-core
date: 2026-12-07
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, runtime, rootfs, deepone-core]
task: 把 runtime/bridge/deepone-core 加进 build-runtime.sh 打包清单，使其编译进 rootfs 的 /opt/dsh-app/
session: unknown
---

# deepone-core 打包进 rootfs

## 派单

- 参考 meow-memory 与 omni-context 的打包方式，把 deepone-core 复制到 `/opt/dsh-app/`，并加入 `inputs_sha`（影响 runtimeVersion）。
- 验收：deepone-core 能编译进 rootfs；session-start.mjs、post-tool-use-security.mjs、read-guard.mjs、skill-on-demand.mjs 都能在 `/opt/dsh-app/` 找到。

## 做法

1. `build-runtime.sh` 的 `inputs_sha` 计算里，按 meow-memory / context-mode / omni-context 的写法加一行 deepone-core 的文件哈希，改动会改变 runtimeVersion。
2. `build-runtime.sh` 调用 `assemble` 时加 `--deepone-core "$HERE/bridge/deepone-core"`，与 `--context-mode` 同一种「源码目录直接入包」方式。
3. `lib/rtbuild.py` 新增 `DEEPONE_CORE = "/opt/dsh-app/deepone-core"` 常量、`--deepone-core` 参数，并在 `cmd_assemble` 里 `add_tree(..., "deepone-core", ...)`，整目录（含 hooks.json）落到 `/opt/dsh-app/deepone-core/`。
4. `rtbuild.py` 两处 origins 统计元组补上 `deepone-core`，避免报告里该来源被漏计。
5. 用最小 assemble fixture（自建 base/node/dsh 假归档）实际跑一遍：确认 5 个文件全部进 rootfs；再带 `--context-mode` 跑一遍，确认 read-guard.mjs 在 `/opt/dsh-app/omni-context/`。

## 结果

- fixture 验证 returncode 0，tar 内命中：`/opt/dsh-app/deepone-core/{session-start,post-tool-use-security,pre-tool-use-index,skill-on-demand}.mjs` 与 `hooks.json`；`/opt/dsh-app/omni-context/read-guard.mjs` 也在。
- `bash -n build-runtime.sh`、`python3 -I -c 'ast.parse(...)'` 均通过；`assemble --help` 显示新参数。
- 未跑完整 rootfs 构建（需下载 Ubuntu/Node 等大件），只验证了打包路径本身。

## 未做

- 真实装备上的端到端构建与 DSH 会话挂载（configPath/pluginRoot 尚未落在仓库，属派单外）。

## 反馈

无。
