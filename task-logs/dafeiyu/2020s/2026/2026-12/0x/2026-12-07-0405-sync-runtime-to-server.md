---
title: 同步本地 runtime 目录到 Linux 服务器
description: 将 /Users/wangh/DeepOne/runtime 同步到 root@14.103.26.104:/root/DeepOne/runtime 并校验一致
date: 2026-12-07
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [sync, rsync, deepone, server]
task: 把本地 runtime 目录同步到 Linux 服务器
session: 2026-12-07
---

# 任务

把 `/Users/wangh/DeepOne/runtime/` 同步到 Linux 服务器 `14.103.26.104` 的 DeepOne 仓库对应位置。

## 做法

1. 查证服务器路径：历史资料显示仓库位置为 `/root/DeepOne`，SSH 方式 `root@14.103.26.104 -i ~/.ssh/linux-wh.pem`。
2. 实际检查发现 `/root/DeepOne` 已被删除（服务器上无任何 `.git` 仓库），按原路径重建 `/root/DeepOne/runtime`。
3. 用 Homebrew rsync 3.5.2 执行 `rsync -az`，源目录带尾斜杠。
4. 排除 `.cache/`、`.work/`（gitignored 的下载与 staging 目录）、`__pycache__/`、`*.log`、`.DS_Store`；其余全部同步，含 `out/`、`out-tawcroot/`。
5. 未使用 `--delete`（目标为新建目录，无需清理）。
6. 校验：文件数 2123、目录 233 与本地一致；7 个关键文件（含 3 个未提交修改、3 个新增测试）sha256 完全相同；`rsync --checksum --dry-run` 无差异输出。

## 结果

- 完成。远端 `/root/DeepOne/runtime` 175,367,666 字节，2123 文件。
- 未同步：`.cache/`（6.8MB，下载缓存）、`.work/`（30MB，staging 源码），均为可再生成内容。

## 异常

- `/root/DeepOne` 原本不存在（2026-12-06 前后被删），本次为新建；服务器上没有完整仓库的其他文件，只有 runtime。
