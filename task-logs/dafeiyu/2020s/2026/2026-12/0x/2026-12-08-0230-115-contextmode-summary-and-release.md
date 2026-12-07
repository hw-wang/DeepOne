---
title: 1.1.5 — Context Mode 摘要调参、runtime/APK 重建、真机复测与提交
description: 按方案 A 把 Context Mode 摘要上限提到 3KB 并改指针文案，重打 runtime 与 APK 装到 Pad，同一 A 股问题复测 11 步 249K，发现摘要受 6 行上限约束，最后提交 1.1.5
created: 2026-12-08 02:30
modified: 2026-12-08 02:30
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, Context Mode, runtime, APK, 发布, 1.1.5]
task: 执行方案 A、重建 runtime/APK、真机复测并提交 1.1.5
session: 2026-12-08 00:10–02:30
---

# 派单

执行方案 A：`SUMMARY_BYTES` 1200 → 3000、指针文案改「ctx_search 不够时再看全文」；重打 runtime、回传、重打 APK、装 Pad、同一 A 股问题复测；然后提交代码、更新 CHANGELOG、版本号处理正确。

# 做法

1. 改 `runtime/bridge/omni-context/tool-result-index.mjs`：`SUMMARY_BYTES = 3000`；指针句改为 `If ctx_search is not enough, the full text is at <path>.`。
2. 同步改 `runtime/tests/omni-context-result-index.test.mjs` 的两处断言（文案、展示文本上限 2048 → 4096）；`node --test` 两个 hook 测试 21/21 通过。
3. 版本号 `app/pubspec.yaml` 1.1.4+002 → 1.1.5+002（本批无用户可感知的新功能，按修订号走）。
4. rsync runtime 到服务器 → `build-runtime.sh` 全量构建：x86_64 `…-1dcb0c8a1002`，arm64 `…-a199858f5d01`（00:19–00:28）；抽检 rootfs 内 `tool-result-index.mjs` 已是 3000/新文案；回传本地。
5. `tooling/build-apk.sh`：`dsh-go 1.1.5 (12080034, 2026-12-08 00:34 UTC+8)`，233.5MB；APK 内 `runtimeVersion = …-a199858f5d01`。
6. `adb install -r` 覆盖安装，App 完成「正在更新运行环境」，诊断页确认内置/已安装 `r15 · a199858f`。
7. 同一问题复测：分享入口送进输入框 → 发送 → 「本轮轨迹」读数 → `/export` 导出会话核对。
8. CHANGELOG 增加 [1.1.5] 小节；`git add -A` 提交 `d297c8e6a`（工作区已清空）。

# 结果

| | 1.1.3 基线 | 1.1.4 第1次 | 1.1.4 第2次 | **1.1.5** |
|---|---|---|---|---|
| 步数 | 10 | 8 | 10 | **11** |
| 单轮 token | 501K | 143K | 181K | **249K** |
| 输入/输出 | 484.6K/16.0K | 139K/3.8K | 177K/4.2K | **244K/4.9K** |
| 缓存命中 | 448K | 85% | 95% | **94%** |
| 工具调用 | 17 | 11 | — | **13**（web_fetch 6、web_search 2、read 2、bash 2、skill 1） |

- defer_loading 仍生效：71 工具 / 48 延后 / 23 可见；system message 18.6KB。
- Context Mode 仍生效：4 条结果被替换，新文案 `If ctx_search is not enough…` 已出现。
- **方案 A 没有带来步数下降**：替换摘要实际只有 0.8–1.2KB，因为 `bestPart` 的「最多 6 行」才是真正的约束，3000B 预算从未被用满；模型仍 read/bash 去捞 spill 全文（2+2 次）。本轮步数/token 偏高主要是模型多抓了 2 个页面（6 次 web_fetch），不是摘要变大造成的。

# 异常与风险

- 本轮中途弹了一次 danger-full-access 确认（grep spill 文件），我在平板上点了「允许本次」；等待 22 分 59 秒不计 token。
- 设备中途锁屏过一次，已解锁继续。
- 提交把 1.1.4 之后积压的两批改动（B–H 组 + token/Context Mode/defer/Memory）一次性带入 1.1.5；与 `2026-12-07-1832-114后修改清单.md` 建议的拆分提交不同，因为派单要求「完整的新版本已提交」。
- CHANGELOG 的 1.1.5 条目已如实写明「摘要仍受 6 行上限约束，后续要改摘要挑选或去掉路径提示」。

# 交付物

- 提交：`d297c8e6a feat: 1.1.5 — Context Mode 原生插件、defer_loading、web_search 修复`
- runtime：`runtime/out/{x86_64,arm64-v8a}/assets/runtime/rootfs-*.tar.xz`（本地与服务器一致）
- APK：`app/build/app/outputs/flutter-apk/app-arm64-release.apk`（1.1.5 / 12080034）
- 设备：已装 1.1.5，runtime `r15 · a199858f`
- 会话导出：`/tmp/deepone-test3/extracted/session.v4.jsonl`（平板 `下载/DeepOne/dsh-session-session-8ed41534-*.zip`）
- 构建日志：`/tmp/build-runtime-1.1.5.log`、`/tmp/build-apk-115.log`
