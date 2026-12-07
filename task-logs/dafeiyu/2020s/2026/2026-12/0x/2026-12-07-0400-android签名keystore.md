---
title: 生成 Android 发布签名 keystore 与 key.properties
description: 按 docs/release.md 的约定为 DeepOne 生成 RSA 4096 发布密钥并写好 app/android/key.properties
date: 2026-12-07
type: task-log
status: done
author: 大肥鱼
originSessionId: unknown
tags: [android, signing, keystore, deepone]
task: 生成 Android 签名 keystore 和 key.properties
session: DeepOne Android 发布签名
---

# 生成 Android 发布签名 keystore 与 key.properties

## 派了什么活

派单：为 `/Users/wangh/DeepOne/app/android/` 生成 Android 签名 keystore 和 `key.properties`；keystore 可放 `~/keys/deepone/` 或 `app/android/`（需 gitignore）；配置文件格式参考 Flutter 官方文档。

## 怎么做

1. 先读 `app/android/app/build.gradle.kts` 与 `docs/release.md`，确认仓库已有约定：`key.properties` 从 rootProject 读取，路径 `/home/you/keys/dsh-release.jks`、alias `dsh`、RSA 4096、validity 36500，`app/android/.gitignore` 已忽略 `key.properties` / `**/*.jks` / `**/*.keystore`。
2. 按该约定 `keytool -genkeypair -storetype PKCS12` 生成 `~/keys/dsh-release.jks`（目录 700，文件 600），口令用 `openssl rand` 生成的 32 位字母数字，未在任何输出或记录中回显。
3. `key.properties` 写 storeFile（绝对路径）/ storePassword / keyAlias=dsh / keyPassword 四项，权限 600。
4. 验证：`keytool -list -v` 显示 PrivateKeyEntry、别名 dsh、SHA384withRSA；四个字段齐全且 storeFile 指向的文件存在；`git check-ignore -v` 确认 `app/android/key.properties` 被 `app/android/.gitignore:13` 忽略。
5. 生成前两处都加了「已存在则拒绝覆盖」保护，避免覆盖已有发布密钥。

## 完成 / 阻塞

完成。

- keystore：`/Users/wangh/keys/dsh-release.jks`（4386 B，600，PKCS12，别名 dsh，RSA 4096，100 年）
- 配置：`/Users/wangh/DeepOne/app/android/key.properties`（149 B，600，已被 git 忽略）
- 证书 SHA256：`4A:2C:44:59:37:D7:16:93:47:81:24:E2:06:BA:8C:7F:92:CA:73:07:05:D1:26:9F:AA:1B:28:76:47:B5:DE:9F`

## 异常 / 需告知派单方

- 口令只存在于 `key.properties`，派单方需自行离线备份 keystore 与口令；密钥丢失等于以后无法发更新。
- 证书 dname 取通用值（CN=DeepOne, OU=Mobile, O=DeepOne, L=Beijing, ST=Beijing, C=CN）。若需换成正式主体信息，须删掉这两个文件重新生成。
- keystore 放在仓库外 `~/keys/`（仓库文档的约定路径），未进 `app/android/`。
- 首次 `rm` 版生成命令被安全策略拦下（deny pattern `Bash(rm *)`），改成不留临时文件后重新执行。
