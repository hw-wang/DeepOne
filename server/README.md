---
title: Linux 服务器构建 Runtime 操作指南
description: 在 root@14.103.26.104 上构建 DeepOne runtime 并取回产物的步骤；APK 构建在本地，与服务器无关
created: 2026-12-07 19:26
modified: 2026-12-07 19:35
type: readme
status: active
author: 大肥鱼
originSessionId: unknown
tags: [runtime, build, linux, server, rsync]
---

# Linux 服务器构建 Runtime 操作指南

本机是 macOS，`runtime/build-runtime.sh` 只能在 x86_64 Linux 上执行。本文讲的全部内容就是：**把 runtime 源码同步到 Linux 服务器、在服务器上构建、把产物取回本地**。

## 一、范围

| 构建物 | 在哪跑 | 脚本 | 要不要连服务器 |
|---|---|---|---|
| runtime（Android 用的 Ubuntu Base + Node.js + DSH rootfs） | x86_64 Linux 服务器 | `runtime/build-runtime.sh` | **要** |
| APK | 本地 macOS | `tooling/build-apk.sh`（`flutter build apk`） | **不要** |

两条构建是分开的、有先后：

```text
服务器 build runtime  →  回传 runtime/out/ 到本地  →  本地 build APK
```

APK 构建只从本地磁盘读 `runtime/out/`（`app/android/app/build.gradle.kts` 的 flavor 用 `assets.srcDir` / `jniLibs.srcDir` 指向它），不访问服务器。所以本文后续所有 ssh、rsync 操作**只服务于 runtime**。

## 二、为什么 runtime 需要 Linux 服务器

- `runtime/build-runtime.sh` 只能在 x86_64 Linux 环境执行：它用 Ubuntu 的 InRelease/Packages 索引解析 deb、用 `xz`/`tar`/`sha256sum` 组装 rootfs，并在构建后做本机 ELF 架构审计。
- 它构建的是给 Android（Termux proot）用的 rootfs：Ubuntu Base + Node.js 24 + DeepSeek Harness（DSH），打上 `runtime/patches/*.diff` 和 `dsh-go-bridge` 插件。

## 三、服务器信息

| 项 | 值 |
|---|---|
| 地址 | `root@14.103.26.104` |
| 密钥 | `~/.ssh/linux-wh.pem` |
| 仓库路径 | `/root/DeepOne` |
| 本机源码 | `/Users/wangh/DeepOne/runtime/` |

服务器上只放 `runtime/`，不放整个仓库。

## 四、操作步骤

### 1. 同步本地 runtime 到服务器

```bash
rsync -az --exclude='.cache/' --exclude='.work/' --exclude='__pycache__/' \
  --exclude='*.log' --exclude='.DS_Store' \
  -e "ssh -i ~/.ssh/linux-wh.pem" \
  /Users/wangh/DeepOne/runtime/ root@14.103.26.104:/root/DeepOne/runtime/
```

说明：

- 只同步 `runtime/`，不同步整个仓库。
- 排除 `.cache/`、`.work/`：两者都是可再生成的下载缓存与 staging 目录（本机各约 7 MB、30 MB），传过去只会拖慢同步。
- 源路径末尾的 `/` 表示同步目录内容；目标路径不存在时 rsync 会自动创建（含父目录）。
- 需要把本地产物一起带过去做增量时，不要加 `--delete`，避免误删远端缓存。

### 2. SSH 登录服务器

```bash
ssh -i ~/.ssh/linux-wh.pem root@14.103.26.104
```

### 3. 在服务器上构建 runtime

首次构建前确认服务器主机工具齐全（脚本启动即检查，缺任一直接报 `missing host tool`）：

```bash
for t in curl sha256sum python3 tar xz gpgv; do command -v $t >/dev/null || echo "missing: $t"; done
```

然后构建：

```bash
cd /root/DeepOne/runtime
./build-runtime.sh                 # 默认两个 ABI：x86_64、arm64-v8a
./build-runtime.sh x86_64          # 只构建一个 ABI
```

说明：

- 首次构建会下载 Ubuntu Base、Node.js、DSH 依赖，时间较长；之后的下载走 `runtime/.cache`，每次运行都会校验 sha256，可重复执行。
- 产物（`<abi>` 为 `x86_64` 或 `arm64-v8a`）：
  - `runtime/out/<abi>/assets/runtime/rootfs-<abi>.tar.xz`
  - `runtime/out/<abi>/assets/runtime/manifest.json`、`licenses/`
  - `runtime/out/<abi>/jniLibs/<abi>/lib{proot,proot-loader,talloc,android-shmem}.so`
  - `runtime/out/<abi>/build-report.json`（ELF 审计、裁剪记录、警告）
  - `runtime/out/manifest.json`（所有 ABI 的索引）
- `COMPRESS=gz ./build-runtime.sh` 可改产 `.tar.gz`；`RUNTIME_LAYERS=1` 拆成 base + engine 两个包（尚未对 Android/host 验证，默认关闭）。

### 4. 同步构建结果回本地

```bash
# 在本地执行
rsync -az -e "ssh -i ~/.ssh/linux-wh.pem" \
  root@14.103.26.104:/root/DeepOne/runtime/out/ \
  /Users/wangh/DeepOne/runtime/out/
```

回传完成，服务器这一步就结束了。`runtime/out/` 在 `.gitignore` 里，不会被提交；之后的 APK 构建只在本地读它，不再连服务器。

### 5. 验证

```bash
ls -lh /Users/wangh/DeepOne/runtime/out/*/assets/runtime/rootfs-*.tar.xz
```

再核一遍远端与本地的哈希一致：

```bash
ssh -i ~/.ssh/linux-wh.pem root@14.103.26.104 \
  'sha256sum /root/DeepOne/runtime/out/*/assets/runtime/rootfs-*.tar.xz'
shasum -a 256 /Users/wangh/DeepOne/runtime/out/*/assets/runtime/rootfs-*.tar.xz
```

哈希一致即回传完整。验证通过后再在本地跑 `tooling/build-apk.sh`。

## 五、常见问题

- **密钥权限**：报 `UNPROTECTED PRIVATE KEY FILE` 时执行 `chmod 600 ~/.ssh/linux-wh.pem`。
- **服务器路径不存在**：`/root/DeepOne` 曾于 2026-12-06 前后被删过一次；直接从步骤 1 重新同步即可，rsync 会重建目录。
- **构建失败、报下载错误**：先看服务器磁盘（`df -h /`），首次构建要下载 Ubuntu Base、Node.js、DSH 依赖，建议预留 ≥ 10 GB；空间不足时清掉 `/root/DeepOne/runtime/.cache`、`.work` 再重跑。
- **报 `missing host tool`**：按步骤 3 的检查装包（Debian/Ubuntu：`apt install curl coreutils python3 tar xz-utils gpgv`）。
- **同一次构建不要两边同时跑**：本地 macOS 上的 `runtime/out/` 与服务器产物同名，回传时是覆盖写。
- **APK 构建出错**：与服务器无关，查 `tooling/build-apk.sh` 和 `docs/release.md`，不要回去连服务器排查。

## 六、相关文件

- 构建脚本：`runtime/build-runtime.sh`（支持变量、产物清单、依赖都在文件头注释里）
- 本机验证：`runtime/test-host.sh`、`runtime/tests/run-guard-tests.sh`
- 本地 APK 构建：`tooling/build-apk.sh`、`docs/release.md`
- 上次同步记录：`task-logs/dafeiyu/2020s/2026/2026-12/0x/2026-12-07-0405-sync-runtime-to-server.md`
