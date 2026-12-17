---
title: DeepOne 更新日志
description: DeepOne 每个版本的变更清单，按 Keep a Changelog 格式维护
date: 2026-12-06
type: doc
status: active
author: 大肥鱼
originSessionId: unknown
tags: [deepone, changelog, 版本]
---

# DeepOne 更新日志

本文件记录每个用户可见版本的改动，格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)。
版本号规则、构建号生成与发布流程见 `omni-dxj/evolutions/DeepPad/product/software/VERSION-MANAGEMENT.md`。

分类：新增 / 改进 / 修复 / 删除。

## [1.1.8] - 2026-12-17

构建号：12171631（2026-12-17 16:31）

### 新增

- 设备验证：支持 Device Owner 工厂预置（`tooling/install-apk.sh --device-owner`），Device Owner 下阻止卸载，保留 `READ_DEVICE_IDENTIFIERS` app op 与数据。
- 安装脚本 `tooling/install-apk.sh` 统一预授予运行时权限与 app op（存储、通知、日历、相机、定位、安全设置、设备序列号、所有文件访问、使用情况统计、安装应用），并逐项校验。

### 删除

- Bot/群聊：删除 `ui/bots`、`bots_state` 及抽屉、通知、功能目录入口。
- 远程功能：删除 `ui/remote`、`lib/remote`、远程状态与配对/SSH/中继/远程会话备份，主机模型精简为本机单主机。
- 模型渠道管理：删除渠道/订阅页面与 provider/subscription 状态、订阅配额、自定义渠道入口；保留 token 用量、账号余额、模型列表、设备验证。
- 分享链接托管：删除 `share_hosted` 目录及分享面板链接、链接宿主与管理页。
- 回复偏好：删除页面、入口与测试。
- 合规阻断页：删除阻断页面与启动阻断分支，校验失败只记录日志，保留发送校验。
- Android Shell：删除 Dart 页面、通道、入口与测试。
- 清理 l10n 中 Remote/远程主机/SSH 与 API Key 残留文案，删除远程专用 arb 文件。

### 修复

- 存储权限：启动时检查共享存储权限，未授权自动请求，失败后弹窗继续请求；授权后自动启动/重启引擎挂载 `/sdcard/DeepOne` 会话。
- Runtime：应用 `jsonl-portable-lease-fallback.diff`，修复 Android 共享存储 FUSE 上 `flock` 返回 ENOSYS 导致新会话创建报错。
- 性能：Pad 交付改为 release APK，修复 debug 构建交互卡顿；待机 CPU 0%。
- 设备验证与安装脚本保证覆盖安装后权限与数据保留。

### 改进

- 思考深度默认改为「低」，选择模型时显示「DeepOne 推荐使用低档」。
- 欢迎页文案顺序改为「Vibe Thinking，画龙点睛」。
- 设置首页账号卡片改为「Deep⊙ne 账号」，不再显示 API Key 与掩码 token。

## [1.1.7] - 2026-12-10

构建号：12101510（2026-12-10 15:10）

### 改进

- 设置页「联网搜索」默认使用新版搜索 API（`searchProvider: deepseek-search-api`、`fetchProvider: deepseek-fetch-api`）：本机每次连接只填补空白字段，已经选过的不覆盖。
- 工具调用默认放行：偏好加载后，新对话默认完全权限并自动应答授权卡，不再逐个弹窗确认；手动选过其他权限的保持不变。
- 合规红线 2 增加 `ignoreWhen`：转述机构/分析师目标价、定义、历史数据放行；无归属的目标价仍拦截。

### 删除

- 语音通话入口：＋ 面板的通话瓦片与聊天页通话流程、设置页「语音通话」整段移除；聊天页右上角电话图标已在 1.1.4 移除。

### 修复

- 导出品牌清理：分享图片文件名为 `deepone-*.png`；配置/插件分享文件名为 `deepone-profile-*` / `deepone-plugin-*`；导出网页标题与内置查看器品牌改为 DeepOne，查看器不再带 dsh-go 下载链接。

## [未发布]

尚未编译的改动见 `omni-dxj/evolutions/DeepPad/product/software/DeepOne需求池.md`。

## [1.1.6] - 2026-12-08

构建号：12082227（2026-12-08 22:27）

### 改进

- 运行时插件与桥分离：`deepone-core`、`omni-context`、`meow-memory` 从 `runtime/bridge/` 迁到 `runtime/plugins/`，`bridge/` 只留 `dsh-go-bridge`；`deepone-core` 只保留 `session-start` / `skill-on-demand` / `tool-defer` 三个插件。
- 产品 Skill 只在网关维护：会话首步由 `session-start` 从网关拉取产品指令注入，失败时保留本地人设；App 通过 `SKILL_BASE_URL` / `SKILL_AUTH_USER` / `SKILL_AUTH_PASS` 传入网关与可选 Basic Auth，并清掉旧版落盘的云端 Skill 缓存。

### 删除

- 移除 iOS 与 HarmonyOS 平台支持：删除 `app/ios`、`runtime/ios`、`tooling/ios`、`runtime/ohos`、`tooling/ohos` 及对应 CI 工作流，补丁系统去掉 `ohos` targetSets，market 去掉鸿蒙静态扫描；Android 是唯一发布平台。
- 删除 Agent 预设编辑器：预设页面、状态、组合逻辑与 13 个相关测试移除，共享 / 导入导出、插件清单、会话概览、新对话与设置页里的预设字段和文案同步清理，伙伴 preset 配置一并删除。

## [1.1.5] - 2026-12-08

构建号：12080034（2026-12-08 00:34）

### 新增

- Context Mode 以原生插件接入（`runtime/bridge/omni-context/tool-result-index.mjs`）：超过 4KB 的工具结果（web_fetch、bash、grep、read 等）写入本地全文索引，模型看到最相关的一段和 `ctx_search` 指针，不再整份进入上下文；整份 read 的拦截由同一目录的 `read-guard.mjs` 负责。
- `defer_loading`（`runtime/bridge/deepone-core/tool-defer.mjs`）：低频工具的完整定义不再随每一步请求下发，模型需要时用 `load_tools` 加载；每步只带 23 个常用工具。
- 设置页新增记忆管理区块：开关、触发时机、存储路径；条目浏览与清空仍是占位。

### 改进

- 记忆反思从「连续 7 个工具步」改为「会话关闭」触发，后台执行，不再出现在对话里，也不占用户可见的 token。
- Context Mode 的替换摘要上限从 1.2KB 提到 3KB，全文路径改成「`ctx_search` 不够时再看」；真机实测摘要仍受 6 行上限约束（多为 0.8–1.2KB），模型仍会读回 spill 文件补细节，后续需要改进摘要挑选或去掉路径提示。

### 修复

- web_search 401 / 404：连接引擎后把搜索端点与模型切到中转站配置（`deepseek-flash`），不再用默认的 `api.deepseek.com/anthropic/v1` 与 `deepseek-v4-flash`。

## [1.1.4] - 2026-12-07

构建号：12071441（2026-12-07 14:41）

### 改进

- 部署参数集中到 `app/assets/config/server.json`：API 地址、认证地址、测试 CA 信任、预装模式、工坊 / 社区 / 统计端点都从这个文件读；改服务器只改文件，不再传 `--dart-define`。版本号仍由编译时注入。
- `build-apk.sh` 不再生成 `relay-endpoints.properties`，原生引擎直接读同一份 `server.json` 启动。
- 预装主题由 Claude 陶土、钴蓝经卷改为 DeepOne 默认（`deep-one-default`）：首次启动复制到用户主题库后即为普通本地主题；该主题不在工坊目录内，不再写工坊回执。

### 修复

- 对话发错服务器：内置渠道默认地址改为读配置文件，连接状态不再因「地址等于默认值」跳过端点推送，引擎与 Dart 两侧使用同一地址。
- 401 鉴权失败即使被引擎报成 `TRANSPORT`，也显示「API Key 无效或已过期」。
- 删除对话页右上角的语音通话图标。
- 输入框提示恢复为「给 DeepOne 发消息…」。

## [1.1.3] - 2026-12-07

构建号：12070910（2026-12-07 09:10）

### 新增

- DeepOne 默认主题预装（深色调配色，新圆环 mark 作为 hero）
- 版本管理体系：CHANGELOG.md（Keep a Changelog 格式）+ VERSION-MANAGEMENT.md（版本号规则与发布流程）
- 7 类免责声明自动追加：投资、医疗、法律、宠物护理、职业规划、心理健康、工程安全相关对话，导出时自动在最终回复后追加免责声明
- 联网搜索免费优先 + New API 兜底：exa → tavily → keenable → parallel → bing → anysearch → New API Search 链式回退，常态 0 元，全挂才花 ¥0.005/次
- 本地 Agent 人格段预装：随 APK 写入 App 托管的 `/root/.dsh/AGENTS.md`，无需联网，首次启动即可用
- 云端 deepone-core Skill：冷启动与回前台（缓存超过 12 小时）异步拉取并校验，原子缓存到 `/root/.dsh/skills/deepone-core/SKILL.md`；每个新会话由 SessionStart 钩子在首轮请求前注入，云端不可用时仅本地人格，功能完整

### 改进

- Logo 全面替换为新圆环设计
  - 品牌 mark：圆环图形，支持浅色/深色/单色三种变体
  - 桌面图标：68 张尺寸（Android + iOS），新图标替代原 DSH Go 鲸鱼
  - 生成中动画：新 mark 呼吸动画（替代鲸鱼精灵图）
  - 开机动画：圆环 mark 居中，渐入渐出（替代鲸鱼动画）

### 删除

- 宠物/伙伴所有 UI 入口与包装层（底层代码保留）
  - 设置菜单「宠物」选项
  - 聊天页宠物舞台（`PetStage`）
  - iOS 画中画宠物叠加层
  - 空状态鲸鱼 hero（已在 1.1.2 隐藏，本轮删除相关代码）
  - 29 处 UI 包装层代码（`showPets`、`petsEnabled` 等）
- 网页版所有入口（web 渲染引擎底层保留）
  - 设置页：「首页（原生/网页）」、「网页版」整节、「打开网页版」、「网页版手机布局」
  - 引擎页：右上角「网页版」按钮
  - 侧栏：网页版切换键
  - 插件页：「隐藏/显示网页版插件」、「仅网页版」徽标、「在网页版设置」跳转
  - 远程控制：「远程控制台」网页入口
  - 46 处改动（设置、引擎、插件、导航、文案）
- 抽屉「网页模式」和「模式」切换按钮

## [1.1.2] - 2026-12-06

构建号：12061502（2026-12-06 15:02 UTC+8）

### 新增

- 手机号注册登录：输入手机号与验证码完成注册（测试阶段验证码固定为 123456）。
- 预装模式：首次启动跳过欢迎页、runtime 下载、权限与连接引导，直接进入主界面（`DEEPONE_PREINSTALLED=true`）。
- 出厂 API Key 预置读取：从 `/system/etc/deepone/api_key` 或应用外部/支持目录的 `deepone_api_key` 读取并写入安全存储（Key 不编进 APK）。
- 首次启动自动请求添加桌面图标（Android 8.0+）。
- 新对话模式简化为「研究模式 / 开发模式」两种，替代原「标准 / 创造」。

### 改进

- 全面替换品牌：`DSH` / `dsh` / `DSH Go` / `dsh-Go` → `DeepOne`（l10n 162 个文件 + Android 字符串资源）；保留技术路径例外（`$DSH_HOME`、`~/.dsh`、`dsh` 命令、`dsh.r2049.cn`、`下载/DSH-Go` 文件夹名）。
- 包名改为 `io.deeppad.deepone`，可与原版 DSH Go 共存。
- runtime（rootfs）预装到系统镜像，首次启动后台静默解包，不再下载。
- 对话输入框提示改为「给 DeepOne 发消息…」。
- 手机操控默认「全程自动」，保留敏感操作（系统设置、权限页、密码、验证码、DeepOne 自身、银行/支付）的人工确认。
- 权限默认值：自动授权读写文件、手机操控、后台运行；无障碍权限由出厂预装脚本在系统层配置。
- 桌面图标替换为 DeepOne 品牌素材；iOS 端 22 个文件随品牌改名。
- 重写 README，移除 DSH Go 的功能描述与社区链接。

### 修复

- proot 依赖版本改为 5.1.107.104（原 5.1.107.102 在仓库 404）。

### 删除

- 应用内版本检查与更新弹窗；删除更新引擎全部代码。
- GitHub Star 弹窗。
- 欢迎页（「把 DeepSeek 智能体装进口袋」）。
- 「准备运行环境」页面。
- 启动页「本机 / 远程主机 / 和角色聊天」选择界面。
- 引导页「选择外观」页面（外观设置保留在设置菜单）。
- 权限授权引导全部 4 页（含「都开好了」汇总页），改为首次启动静默授权。
- 「连接 DeepSeek」引导页。
- 对话界面桌宠（小鲸鱼）。
- 工作区「看看工作区 / 写个小脚本 / 新建项目 / 讲讲Git」四个示例。
- 界面底部动态提示信息。
- 伙伴 / 宠物的所有用户可见入口。
- 原作者 CCCC 的相关信息。

## [1.1.1] - 2026-12-03

### 新增

- 基于 DSH Go 1.6.1 fork 初始化 DeepOne 项目（细节见 `VERSION_HISTORY.md`）。
