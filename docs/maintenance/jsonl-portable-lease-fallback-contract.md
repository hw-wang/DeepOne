---
title: JSONL 会话写锁在无 flock 文件系统上的回落
description: 记录 session.lock 的 flock 在 Android 共享存储（FUSE）返回 ENOSYS 时，补丁如何改用独占创建维持互斥
created: 2026-12-11 15:55
modified: 2026-12-11 15:55
type: doc
status: active
author: 大肥鱼
originSessionId: unknown
tags: [DSH, 补丁合同, flock, FUSE, Android]
---

# JSONL 会话写锁在无 flock 文件系统上的回落

基底 DSH 0.2.2-rc.1（runtimeVersion r15-dsh0.2.2-rc.1-node24.22.1-ubuntu24.04.5-54b0f2058efc，baseId 4e5b05dadfef6bb2a6dbd00872ec8309320b1fc9c12b922d7a50157d6737fc38）。

## 问题

`dsh-session-persistence-jsonl` 的写所有权由 `SessionWriteLease.acquire` 取得：`open(<sessionDir>/session.lock, "w")` 后调用 `@deepseek-ai/node-addon-system/flock` 的 `tryLockExclusive(fd)`，再比对 inode。除 EAGAIN/EWOULDBLOCK 外，任何错误都原样抛出，错误文本是 `${errno}: flock failed`，在 DeepOne 里显示为「本轮出错了 UNKNOWN ENOSYS:flock failed」。

上游注释写明只有浏览器 worker 把 flock 桩成立即成功（单进程），POSIX 分支没有「文件系统不支持 flock」的回落。

DeepOne 自 2026-12-11 03:27 的「Runtime/APK 拆分与用户数据分离」起，把 `sessions` 目录 bind 到 `/sdcard/DeepOne/sessions`。Android 共享存储是 MediaProvider FUSE，`flock` 在那里返回 ENOSYS（errno 38，`Function not implemented`）：同一台设备 `/data/local/tmp` 上 flock 成功、`/sdcard/Download` 上失败。结果是每个会话的每次写入都失败，DeepOne 全天不可用。proot 本身放行 flock（此前会话在私有 ext4 上一直正常），问题只在 FUSE。

2026-12-08 的《用户数据分离实施方案》探测项 6 已预判这一点（「session.lock 的 flock 在 FUSE 上是否有效，Android 要另做」），本次是该预判的落地。

## 改动

`node_modules/@deepseek-ai/dsh-session-persistence-jsonl/lib/index.js` 三处：

1. 新增 `isLockUnsupported`：只把 ENOSYS / EOPNOTSUPP / ENOTSUP 视为「该文件系统没有 flock」。
2. `SessionWriteLease.acquire` 捕获到上述错误时改走 `acquirePortableLease`：在 `session.lock.owner` 上 `open(..., "wx", 0o600)` 独占创建，写入 `<pid>\n`；EEXIST 时读记录，持有者 pid 已不存在（`process.kill(pid, 0)` 得 ESRCH）则删除记录并重试，否则抛 `SessionAlreadyOwnedError`。最多 8 轮。
3. `release` 对 `kind === "portable"` 删除记录后再关闭描述符；记录格式（`<pid>\n`）与「持有者已死才接管」的判断沿用同仓 `dsh-atomic-write` 的文件锁做法。

未改：flock 可用时的原路径与 inode 校验、Windows 命名信号量分支、锁文件名与所在目录、会话格式/内容/权限、正常关闭语义。回落在同一处生效，`dsh-go-deletion` 的 `.dsh-go-lifecycle` 锁一并覆盖。

`session.lock` 仍会创建并保留（与上游一致）；额外产物只有 `session.lock.owner`，持有期间存在、释放即删。

## 验证

`runtime/tests/jsonl-portable-lease-fallback.test.mjs` 在 Linux 构建机上分两次起 fixture（`portable-lease-worker.mjs`）：一次用真实 flock，一次用 `module.registerHooks` 把 flock 换成抛 ENOSYS 的桩。断言：flock 可用时不写 `.owner`；ENOSYS 时取得租约并写 pid、释放后删除；持有者进程仍存活时第二个写者得到 `SessionAlreadyOwnedError`；持有者 pid 不存在时接管并清理残留。

真机（J045BACGEK00007700）已验证：打补丁的运行时上线后，会话目录出现 `session.lock.owner`，DeepOne 恢复正常对话。

已知限制与 `dsh-atomic-write` 相同：记录靠 pid 判断持有者是否存活，重启后 pid 被无关进程复用时理论上会误判为仍在占用（概率极低，且只在 flock 不可用的文件系统上生效）。

会改 runtimeVersion；Android 未重新编译，本次只替换了设备上的 runtime bundle。不改 pins，由既有构建流程生成版本。
