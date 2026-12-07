---
title: 编译 1.1.4 APK、安装到 DeepPad 并实测 token 消耗
description: 用新 runtime 打包 APK 安装到平板，同一 A 股问题跑两次，实测单轮 token 从 501K 降到 143K / 181K，未达 70–90K 目标，并给出原因
created: 2026-12-07 20:22
modified: 2026-12-07 20:22
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, APK, DeepPad, token, defer_loading, context-mode]
task: 编译 APK 装到 Pad，跑同一 A 股问题，验证 token 是否下降
session: 2026-12-07 19:52–20:22
---

# 派单

在 runtime 重建完成之后继续：本地编 APK → 装 Pad → 用同一 A 股问题跑一轮 → 看 token 消耗 → 对照 501K，目标 70–90K。

# 做法

1. `tooling/build-apk.sh` 编 release arm64：`dsh-go 1.1.4 (12071956, 2026-12-07 19:56 UTC+8)`，Gradle 160.6s，整轮约 7 分钟，产物 `app/build/app/outputs/flutter-apk/app-arm64-release.apk`（233.5MB）。
2. 核对 APK 内 `assets/runtime/manifest.json`：`runtimeVersion = r15-dsh-…-2d4574e8ad87`，`rootfsSha256 = 247478e1…`，与服务器构建一致，确认打进的是新 runtime。
3. `adb install -r` 覆盖安装成功（versionCode 12071956 > 原 12071441）；启动后 App 显示「正在更新运行环境」，约 1–2 分钟后引擎恢复（127.0.0.1:3080 返回 401，即 `dsh web` 在跑）。
4. 用 `am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT '总结一下今天的 A 股市场发生了什么？'` 走 App 的分享入口，问题原文进入新会话输入框（分享文本 ≤20000 字会直接填进输入框而非变成附件），再点发送——等价于用户手输同一句话。
5. 一轮跑完后点消息底部「本轮 X 秒 · N 步 · T tokens」打开「本轮轨迹」，读输入/缓存命中/输出；并用 `/export` 命令把会话导出到 `/sdcard/Download/DeepOne`，`adb pull` 回来核对 `request/header` 的工具数与 defer 标记。

# 结果

| | 1.1.3 基线 | 新包第 1 次 | 新包第 2 次 |
|---|---|---|---|
| 步数 | 10 | 8 | 10 |
| 单轮 token 合计 | **501K**（500,639） | **143K** | **181K** |
| 输入 / 输出 | 484.6K / 16.0K | 139K / 3.8K | 177K / 4.2K |
| 缓存命中 | 448K | 85% | 95% |
| 耗时 | — | 42 秒 | 2 分 20 秒（含人工确认 1 分 39 秒） |
| 峰值上下文 | 70,819 tokens | 约 20K（界面「上下文已用 2%」） | 约 10K（1%） |

- 相对 501K：第 1 次降 71.5%，第 2 次降 63.9%，两次平均约 162K（降约 68%）。**token 确实降下来了，但没到 70–90K 的目标。**
- 断言「降了」的依据是 App 自己统计的 `usage` 汇总（与 501K 同一口径：单轮内各次请求之和）。

# 为什么没到 70–90K

1. **每步固定开销约 17.5K，是主要成本。** 两次分别 139K/8 和 177K/10，平均每步都落在 17–18K。这条曲线说明不是某一次巨量结果重复进入上下文，而是每一步都要重发「系统提示 + 工具定义 + 历史」。
2. **defer_loading 生效了。** 新会话 `request/header` 共 71 个工具，48 个 `defer_loading: true`，仅 23 个可见；可见定义合计 24.2KB，延后定义 41.5KB（旧会话 69 个工具、0 延后、合计 63.8KB）。若 48 个延后定义仍随请求发送，每步光工具就多 1 万 token 以上，8–10 步必然超过 180K，实测 139K/177K 反推延后定义没有计入 prompt。
3. **系统提示变大了。** 旧会话 system/message 14.5KB，新的 18.6KB（新增 context-mode 说明、deferred-tools 目录段）。
4. **Context Mode 的 PostToolUse 是生效的（初判有误，此处修正）。** 第 1 次会话 11 条工具结果里有 6 条被换成了「[context-mode] The full output (N B) is stored as …」，包括 web_fetch（4345B、7160B）和 read（5077B、22700B）；替换只会在 ctx_index 成功后才发生。模型随后去 `read` 的 `/tmp/dsh-spill-…` 文件，是本插件自己 `saveFullText` 写出来的（文件名 `<hash>-web_fetch.txt` / `-read.txt` 与 suggestedName 一致），加提示语「Full text: … Read it with offset / limit」邀请模型去读，所以多花了 1–2 步。DSH 自带的 spill-policy（dsh-base，`maxInlineTokens: 12500`）在本次测试里一次都没触发。
5. **基线本身被 web_search 401 污染。** 1.1.3 那次第 2 步就遇到搜索鉴权失败，后面用 bash 直连腾讯/东财/新浪接口绕，10 步里有相当部分是失败重试；这次 web_search 正常（已修）。所以 501K→143K 有一部分是修复带来的「少走弯路」，不能全记在 token 优化上。

结论：能砍的两块还剩「23 个可见工具 + 18.6KB 系统提示」和「结果被替换后模型仍按提示语去读 spill 文件（多 1–2 步）」，都要改代码配置，超出本次 build/测试范围。

# 补测：Context Mode 端到端可用（20:08–21:09）

- 新开会话，问「用 ctx_search 搜索“上证指数 收盘”，把命中的 source 列表和第一条内容给我」：模型 2 步、4.2 秒返回了上一会话索引的 21 世纪经济报道正文（上证 3600.62、深成 10599.24 等），说明 MCP server 在跑、`ctx_index` 写入了、`ctx_search` 能跨会话检索（存储在 `/root/.dsh/storages/context-mode`）。
- 设备诊断页：内置版本 / 已安装版本均 `r15 · 2d4574e8`，引擎 `0.2.2-rc.1`，地址 `http://127.0.0.1:3080`。

# 验证与异常

- App 内版本：关于 DeepOne 1.1.4 (12071956)；引擎运行中（DeepOne 0.2.2-rc.1）。
- 第 2 次跑时模型要 `cat /tmp/dsh-spill-…`，触发 danger-full-access 确认，我在平板上点了「允许本次」一次；该等待 1 分 39 秒，不计 token。
- 为了探查引擎接口，设过 `adb forward tcp:38080 tcp:3080`，`dsh web` 要鉴权（401，token 在 App 内存里），没有继续尝试。
- 设备屏幕中途休眠过一次，已唤醒并设 `svc power stayon true`；未装任何第三方 App，未改 App 设置。
- 第 1 次会话导出：`/tmp/deepone-test/dsh-session-session-640fbfbb-635e-43de-98ba-91c752aadf81.zip`（平板 `下载/DeepOne/` 里也有）。会话 JSONL 无 usage 记录，token 数只能取 App 轨迹页。

# 交付物

- APK：`/Users/wangh/DeepOne/app/build/app/outputs/flutter-apk/app-arm64-release.apk`
- 构建日志：`/tmp/build-apk-2026-12-07.log`
- 会话导出（一次测试样本）：`/tmp/deepone-test/extracted/session.v4.jsonl`，平板 `/sdcard/Download/DeepOne/dsh-session-session-640fbfbb-*.zip`
