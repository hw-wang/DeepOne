# DeepOne

**完整的端侧 AI Agent，你对 AI 的一切需求，尽在 DeepOne**

DeepOne 是运行在 Android 设备上的 AI Agent 应用，基于 [dsh-Go](https://github.com/ccch1mneyyy/dsh-Go) 开发。Agent 本体在本地运行，对话记录和个人数据存储在设备端，模型推理通过网络调用 DeepSeek API。

<p align="center">
  <a href="LICENSE"><img alt="License AGPL-3.0" src="https://img.shields.io/badge/License-AGPL--3.0-blue?style=flat-square"></a>
  <a href="https://github.com/ccch1mneyyy/dsh-go"><img alt="Based on dsh-Go v1.6.1" src="https://img.shields.io/badge/Based%20on-dsh--Go%20v1.6.1-green?style=flat-square"></a>
</p>

## 特性

- **端侧 Agent 运行时**：Agent 逻辑在设备端执行，不依赖云端中转
- **数据留在本地**：对话记录和个人数据存储在设备端，不上传到任何服务器
- **一站式体验**：Agent 能力、会话管理、工具调用集成在一个应用
- **开源透明**：AGPL-3.0 协议，代码完全公开

## 开发状态

🚧 **Alpha 阶段**：当前正在进行品牌替换与功能定制，尚未发布稳定版本。

## 本地开发准备

首次 clone 后先启用仓库自带的 Git 钩子（提交前用 gitleaks 扫描暂存内容）：

```bash
./scripts/install-git-hooks.sh          # macOS / Linux / Git Bash
scripts\install-git-hooks.bat           # Windows CMD
```

钩子只扫描暂存内容，约 0.04 秒。未安装 gitleaks 时只提示、不阻塞提交；安装方式：

```bash
# macOS
brew install gitleaks

# Windows
scoop install gitleaks
# 或
winget install Gitleaks.Gitleaks

# Windows Server / 有 Go 的环境
# 从 https://github.com/gitleaks/gitleaks/releases 下载 gitleaks.exe 放进 PATH
# 或：go install github.com/zricethezav/gitleaks/v8@latest
```

CI 在每次 push / PR 跑一次；每周日凌晨跑全历史扫描，发现命中会开（或更新）一个 Issue。误报请写进 `.gitleaks.toml` 的 allowlist，不要整体关闭规则。

## 与 DSH Go 的关系

**DeepOne 是 [DSH Go](https://github.com/ccch1mneyyy/dsh-Go) 的独立分支（fork）**，基于 v1.6.1 版本开发。

### 为什么独立维护？

1. **上游不接受外部 PR**：DSH Go 官方声明暂不接受任何外部 Pull Request，因此我们无法向上游贡献代码。
2. **不同的产品方向**：DeepOne 针对特定硬件（DeepPad）和使用场景进行深度定制，与 DSH Go 的通用移动端定位不同。
3. **独立演进**：我们会持续跟踪 DSH Go 的技术更新，但不会向上游提交任何改动。

### 我们的改动

- 去除 DeepSeek 品牌（启动页、logo、应用名、小鲸鱼悬浮窗）
- 内置 BuyToken API 配置（无需用户手动填写）
- 简化语音输入实现（调用系统输入法，不内置语音引擎）
- 其他针对 DeepPad 硬件的优化

### 致谢

感谢 [ccch1mneyyy](https://github.com/ccch1mneyyy) 和 DSH Go 团队的开源贡献。DeepOne 的技术基础完全来自 DSH Go，我们遵守 AGPL-3.0 协议，并清楚标注来源。

**重要**：DeepOne 与 DSH Go 官方无关联，不代表 DSH Go 官方立场。如需使用 DSH Go 官方版本，请访问 [DSH Go 仓库](https://github.com/ccch1mneyyy/dsh-Go)。

## 许可证

本项目继承 DSH Go 的 [AGPL-3.0](LICENSE) 许可证。部分第三方组件和素材以各自声明为准，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

**品牌与素材**：DSH Go 的名称、标识、Deepy 小鲸鱼和鲸娘形象不在 AGPL 授权范围内。DeepOne 在替换品牌过程中会移除这些受保护素材，使用自己的品牌标识。

---

<p align="center"><sub>DeepOne 基于 <a href="https://github.com/ccch1mneyyy/dsh-Go">DSH Go v1.6.1</a> 开发，与 DSH Go 官方和 DeepSeek 官方均无关联。</sub></p>
