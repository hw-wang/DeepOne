---
title: meow-memory 预装包来源与重建方法
description: 记录 runtime/bridge/meow-memory 里预编译产物的上游仓库、提交、构建命令与文件清单，供升级时重建
date: 2026-12-07
type: doc
status: active
author: 大肥鱼
originSessionId: unknown
tags: [DeepOne, meow-memory, 依赖来源]
---

# meow-memory 预装包

`runtime/bridge/meow-memory` 是 `meow-memory` 的**预编译产物**，不是源码。设备上不联网安装、不跑 `prepare`，由 `build-runtime.sh` 原样复制进镜像的 `/opt/dsh-go/meow-memory`。

## 来源

| 项 | 值 |
|---|---|
| 上游 | https://github.com/Phant0Meow/dsh-meow-memory |
| 提交 | `1c49db2bb397ec8e1576a9fdd37b0cacc3e6f37d`（2026-12-05 01:37 +0800，main） |
| 版本 | `0.33.6` |
| 许可 | MIT |

上游未发布到 npm registry（`npm view dsh-meow-memory` 与 `npm view meow-memory` 均 404），包名是 `meow-memory`，只能从 git 构建。

## 重建

```sh
git clone https://github.com/Phant0Meow/dsh-meow-memory.git
cd dsh-meow-memory && git checkout 1c49db2b
npm install --registry=https://registry.npmmirror.com   # prepare 调 build.mjs
```

然后只取以下产物覆盖本目录（不取 `*.map`，不取 `node_modules`、`src/`、`tests/`）：

- `lib/index.js`（宿主入口，ESM，约 266 KB）
- `lib/client.js`（Web 端 bundle，约 157 KB）
- `lib/prompts/**`（zh / en / pt-br 三套 prompt 语言包）
- `package.json`（`dsh.bundle.patch` 与 `dsh.client.platform` 两个字段是宿主识别插件所需）
- `cordis.patch.yml`、`LICENSE`

## 运行期依赖

- `node:sqlite`（宿主 Node 24.22.1 提供，无原生模块）
- peer：`@deepseek-ai/schemastery`、`@deepseek-ai/dsh-llm`，由 `/opt/dsh` 里的宿主解析（锁文件 `runtime/locks/dsh-0.2.2-rc.1` 中版本分别为 3.19.0 / 0.2.2-rc.1）
