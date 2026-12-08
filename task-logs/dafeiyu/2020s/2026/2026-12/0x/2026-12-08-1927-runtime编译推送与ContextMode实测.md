---
title: 编译推送 Runtime 并在 Pad 实测 Context Mode 目录式摘要（口径已修正）
description: 服务器编译 arm64 Runtime、拉回产物、构建安装 APK 12081911；Pad 同题 low 对比：旧摘要 275K/13 步 → 新摘要 547K/19 步（+99%），拆解 token 翻倍来源并给出砍请求数方案
created: 2026-12-08 19:27
modified: 2026-12-08 19:45
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, ContextMode, runtime, APK, token, 复盘]
task: 编译改动后的 Runtime，推送到 Pad，测试 Context Mode 优化效果
session: 2026-12-08 Context Mode 摘要优化实测
---

# 任务

派单：把 `tool-result-index.mjs` 的目录式摘要改动编译进 Runtime，装到 Pad（尾号 7700），用同题对话测 token 与 ctx_search 次数。

# 怎么做

1. rsync `runtime/` 到 14.103.26.104（排除 `.cache` `.work` `out`），核对改动文件 sha256 一致。
2. 服务器后台跑 `./build-runtime.sh arm64-v8a`（19:06:51–19:09:47，约 2 分 56 秒）；从 rootfs 抽出 `opt/dsh-app/omni-context/tool-result-index.mjs`，sha256 与本地 40efb20c 一致；版本 `r15-...-05e048309d5a`（旧包 024673daf2cc）。
3. rsync 拉回 `out/arm64-v8a` 与 `out/manifest.json`，本地 rootfs sha256 d831b65e 与服务器一致（156,938,072 B）。
4. `tooling/build-apk.sh` 构建 release arm64：Gradle 178.7 秒，产物 233.6 MB，versionCode 12081911（旧装 12080935）。
5. `adb install -r` 成功；首次启动「正在更新运行环境」150 MB（约 25 秒）。
6. 用 ShareActivity 注入与旧 low 会话完全相同的中文提问，low 档跑完（1 分 40 秒）。
7. `/export` → 存到「下载」导出新旧会话 JSONL，同脚本统计。

# 结果（口径已修正）

第一版报告拿 **high** 的 617K 当基线，错误。正确对比是同为 **low**、同一句提问：

| 项 | 旧摘要 low（session-5666a150，17:50） | 新摘要 low（session-76ba1532，19:18） | 变化 |
|---|---:|---:|---:|
| Pad 显示 | 275K tokens，13 步 | 547K tokens，19 步 | **+272K（+99%）** |
| 请求 / 步 | 13 | 19 | +6 |
| 工具调用 | 21 | 31 | +10 |
| web_search | 3 | 7 | +4 |
| web_fetch | 9 | 17 | +8 |
| 被替换 fetch | 7 | 11 | +4 |
| ctx_search | 9 | 6 | -3 |
| 工具结果合计 | 41,408 B | 77,719 B | +88% |
| 单条摘要均值 | 997 B | 1,811 B | +82% |
| 平均每请求 prompt | 20,661 | 28,330 | +37% |
| 最后一条请求上下文 | 29,433 | 42,651 | +45% |

- token 翻倍拆解：多 6 个请求 × 平均 28.3K ≈ +170K；平均 prompt 变大 7.7K × 13 ≈ +100K；输出 +2.4K；合计约 +272K，与实测一致。
- 请求变多不是摘要本身多花了 6 次，而是**模型自己多查了**：搜索 3→7、抓取 9→17，工具轮次从 12 涨到 18。
- 摘要是真变大了（997→1,811 B/条），且 `[章节]` 里混入导航/logo/登录链接（抽查一条 20 行里约 14 行是这类），占掉 40% 预算，但这不是翻倍的主因。
- 目录格式确认生效：11 条替换全部为 `[章节]` + `[匹配内容]`，尾部 `The full output (8616 B, 69 lines, 34 sections) is stored as …`；旧格式无 `[章节]`，尾部只有 `(N B)` 与 `best-matching part`。
- 回答质量按 R0 反馈：本次最好，高于此前 high。

# 为什么 19 次请求

19 = 18 个工具轮 + 1 次最终回答；每个工具轮都是一次模型请求。18 轮里平均 1.7 个工具，主要是 17 次 fetch 分散在 8 个轮次、7 次搜索分散在 6 个轮次。旧 low 只有 12 个工具轮。

# 砍请求数的方案（保持回答质量）

1. **研究预算写进 deepone-core**：每次提问 ≤3 次 web_search、≤10 次 web_fetch、同域名 ≤2 篇、ctx_search ≤4 次；本次 7/17/6 全部超。
2. **首轮列全 URL、并行抓**：要求先把 5–8 个候选 URL 列出来，一轮 fetch 完；当前 1.7 工具/步，可提到 3–4，fetch 轮次从 8 压到 3。
3. **章节只收标题**：过滤 logo/导航/注册/纯链接行，去重，最多 12 行，省下的预算给第 3 段摘录；摘要信息密度上来，补抓会少。
4. **ctx_search 单次 ≤2 KB + 跨调用去重**：当前 5.2 KB/次，是旧版 2.9 KB 的 1.8 倍。
5. 预期：请求 19→12–14，平均 prompt 28K→24–26K，总 token 300–340K，保留现在的答案质量。

# 交付物

- Runtime：`/Users/wangh/DeepOne/runtime/out/arm64-v8a/assets/runtime/rootfs-arm64-v8a.tar.xz`
- APK：`/Users/wangh/DeepOne/app/build/app/outputs/flutter-apk/app-arm64-release.apk`
- 会话 JSONL：`/tmp/deepone-sess/session.v4.jsonl`（新 low）、`/tmp/deepone-base/session.v4.jsonl`（旧 high）、`/tmp/sess/sessions/--root-workspace--/session-5666a150-*`（旧 low）
- Pad 下载：`/sdcard/Download/DeepOne/dsh-session-session-76ba1532-*.zip`、`...-55f3b391-*.zip`

# 反馈

针对 2026-12-08 19:35 R0 反馈：基线用错了档位（617K 是 high，low 是 275K）；已按 low 对 low 重算，结论从「省 11%」更正为「**翻倍（+99%）**」。

## 追加分析（R0 第二轮要求，20:05）

1. **平均 prompt 20,661→28,330**：固定 system/tool schema 不变；工具结果 23,150→45,000 B/请求，其中 skill +11,385、fetch +7,891、search +5,573、ctx -1,133；assistant 历史 +5,212；user 前导 +558。按 3.86 B/token ≈ +7.2K/请求。总量 +272K ≈ 多 6 请求 ×20.7K（124K）+ 每请求变胖 142K。
2. **质量与 prompt**：新答 2,452 字 / 105 个数字，旧答 2,989 字 / 127 个数字；质量提升来自多抓的 5 个来源（CNBC、21 财经、stockanalysis 统计页、网易、东方财富）带来的新事实，不是 prompt 变长本身。
3. **logo/登录进 `[章节]`**：`bestPart()` 取「前 20 行非空不重复行」，web_fetch 结果开头是 Fetched/声明/标题/logo/注册登录/栏目导航，未过滤。修法：丢注入行、链接归一化后为空即弃、优先 `#` 标题、导航词表、≤12 行。
4. **平衡方案（不限搜索/抓取数量）**：并行化（19→10–11 步，-200K，关键）、章节净化（-20K）、ctx_search ≤2KB（-20K）、skill 从 11.5KB 瘦到 4–5KB（-37K）、同 URL 去重。预期 547K→250–280K，保留 17 篇来源与质量。
5. 分析已续写进 `omni-dxj/evolutions/DeepPad/product/software/2026-12-08-ContextMode拦截效率分析.md` §9。

## 追加分析（并行化，20:30）

- 每一步都是 reasoning + 1–2 个 tool-call，模型在「读上一步 → 判断缺什么 → 挑 1–2 个动作」；旧 low 3 次搜索就够，新 low 不断发现新线索（辞任/内控/10-Q）→ 7 搜 17 抓。
- 引擎侧支持并行：`dsh-agent-loop/lib/index.js:1162` 一次执行全部 tool-call，`DEFAULT_MAX_PARALLEL_TOOL_CALLS=10`；限制在模型习惯，不在 API。
- 方案 A：在服务器 `/srv/skills/deepone-core` 增 §5.5 研究节奏（先列 5–8 个 URL、同一步全部 fetch、最多 3 轮）；App 经 `cloud_skill.dart` 拉取，启动/回前台刷新。
- 方案 C 保底：`dsh-tool-web/lib/index.js:309` 的 web_fetch 单 url → `urls[]` 批量，需 patch + pins，成本高。
- 预期 19 步→7–9 步，547K→210–260K，来源数量不变；验证看「每步 tool-call ≥3、总步数 ≤10」。
- 分析写入分析文档 §10。

## 追加：skill 加并行指令（20:34，R0 决定只改 skill）

- 目标：`root@14.103.26.104:/srv/skills/deepone-core`（实际是无扩展名文件，不是目录；Caddy `/skills/*` → 127.0.0.1:3010 `/opt/deepone-skills/server.py`，每次请求读文件并算 ETag）。
- 备份：`/srv/skills/deepone-core.bak-20260812-203341`。
- 在 §5.2 后插入 §5.5「研究节奏：尽量并行」：拆 2–4 个子问题、一次 search 带 3–5 条 query、URL 一次列全（5–8 个）、同一步全部 fetch、ctx_search 与下一批 fetch 同步发、不限制研究轮数质量优先。
- 版本 1.3.0→1.3.1，modified 2026-12-08；文件 11,344→11,803 B，sha256 `64253c602c853e0f…`。
- 验证：服务端 ETag 变为 `"v2-64253c602c853e0f"`；重开 Pad App 触发冷启动刷新，`GET /skills/deepone-core` 返回 200（20:34:24），设备已拿到新 skill。
- 第一次插入时本地 shell 把反引号当命令执行，导致工具名丢失；已用 stdin heredoc 重写修正并复核。

## 追加：Pad「skill 没下来」排查（20:54）

- 设备端（proot 终端实测）：`/root/.dsh/skills/deepone-core/SKILL.md` 存在，**11,803 B，Dec 8 20:34**，`version: 1.3.1`，§5.5 全文在（`sed -n 203,216p` 已核对）。
- 元数据 `/root/.dsh/dsh-app/deepone-core.json`：`etag "v2-64253c602c853e0f"`、`sha256 64253c60…`、`fetchedAt 2026-12-08T12:34:23Z`，与服务器文件完全一致。
- 服务器日志：20:34:24 `GET /skills/deepone-core 200`；此前 19:14:47 是 304。
- 结论：**已经下载成功**，是 20:34 force-stop + 冷启动触发的刷新。R0 若在 20:34 前检查、或按 `com.deepone.app` 路径查，会看到旧文件/查不到。真实包名 `io.deeppad.deepone`，文件在 app 私有 rootfs 内，未 root 不能用 adb 直接读，得用 App 终端。
- 刷新机制：冷启动必刷；回前台仅当缓存超 12 小时；运行中的 App 不会自动更新。强制刷新=force-stop 后重开。
- 会话侧：20:34 前开始的对话，上下文里的 skill 仍是旧的；要验证 §5.5 需新开会话（20:47 那个新会话是刷新后的）。
