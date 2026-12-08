# 选择 DSH 补丁（targetSets）

## 目的与边界

Android 构建应用 `targetSets.android` 里的全部补丁，现在是 235 个，公共 diff 和各版本 pin 对象保持 main 原字节与数值。补丁是 **DSH npm 前缀树的文件字节**：构建工具、构建报告、时间戳或压缩器仍可能改变完整 runtime / APK 的字节，本包不宣称整体产物与某个旧版本完全相同。

## 显式集合

`pins.json` 为 schema 2，保留 `patches → DSH version → file → before/after` 结构，并声明目标集合：

```json
{
  "schema": 2,
  "targetSets": { "android": ["审核过的补丁名.diff"] },
  "patches": {}
}
```

上述 JSON 只表示结构，文件里的实际名字才是权威集合。应用顺序只有一个来源：`series`（每个 `.diff` 恰好一行）。集合必须等于目录中全部 `.diff`：新增未登记文件、声明了不存在的文件、集合中的重复项、缺少目标集合，均在改写任何文件前失败。`--record` 也不能自动把未知补丁归入目标集合。

目标来自显式声明，不从文件名推断。`targetSets` 可以声明多个目标；当前仓库只声明 `android`。新增目标时，它的数组按 `series` 顺序书写，`series` 是全部目标共用的唯一顺序。

## 严格链、幂等和错误目标拒绝

patcher 先选目标集合，再构造 before/after 链。它在写入前核实所有选中 diff 的文件列表、版本 pins 和输入状态，且只接受该链明确列出的原始、中间或最终摘要。较长链的已知中间状态也可继续。

未在 `targetSets` 中声明的目标（例如 `--target ohos`）在读取 pins 之后、写入任何文件之前失败。若声明了多个目标，patcher 还会核对被排除目标的 diff：它们触及、而本目标未修改的文件，必须是 `series` 顺序中的第一个 before 摘要，防止把别的目标的输出当作本目标结果而静默保留。错误目标必须换一个干净前缀；工具不自动反向移除补丁。

`--target` 必须显式指定，没有默认值；`--record` 同样必须指定。`build-runtime.sh` 显式传 `--target android`，新增构建/测试脚本也必须声明目标。

`--out` 输出补丁名 JSON 数组，以兼容 runtime manifest。`--target-report` 记录目标、选中/排除集合，以及只由选中 patch 字节、该版本 pins 和对应 companion 形成的 `inputSha256`；Android 构建 recipe 用这个字段，而不是对整个 patches 目录取摘要。

## 命令

以下示例使用 `runtime/locks/dsh-0.2.2-rc.1/` 的 `package.json` 和 `package-lock.json` 准备的干净前缀，安装的 DSH 版本与 `--dsh-version` 一致。

```sh
python3 -I runtime/lib/rtbuild.py patch-dsh \
  --prefix /absolute/pristine-dsh-prefix \
  --dsh-version 0.2.2-rc.1 --target android \
  --out /absolute/android-patches.json \
  --target-report /absolute/android-target.json
```

记录新版本时，先审源码/差分并登记 `targetSets`，再从相应原始版本的前缀运行 `--record --target android`。它记录的是明确选中集合，不能拿一棵未知修改状态的树作为新基线。当前完整 pins 为 0.2.2-rc.1 配齐；保留的 0.2.1-rc.2、0.2.1-rc.4 部分 pins 不代表这些版本支持当前完整补丁链。

## 验证

单元测试覆盖严格 unified-diff 应用、显式目标选择、三阶段中间状态、未登记/缺失/重复集合、缺少后续 pin 时零写入，以及声明多个目标时的交叉污染拒绝。设置 `DSH_FS_LOCAL_ORIGINAL_JS` 可启用真实 npm fs-local 字节用例，避免跳过该门。

```sh
DSH_FS_LOCAL_ORIGINAL_JS=/absolute/pristine-prefix/node_modules/@deepseek-ai/dsh-fs-local/lib/index.js \
  python3 -I -B runtime/tests/test_patch_dsh.py
```

## 历史

2026-12-08 删除 HarmonyOS 支持：`targetSets.ohos` 及 37 个 OHOS 专用 diff 一并移除（文件在 git 历史中），patcher 不再硬编码 `android/ohos` 这对目标名。`series` 中仍保留 5 个名字带 `ohos-` 的补丁（`ohos-api-gateway-idle`、`ohos-web-converter-lazy`、`ohos-client-hmr-idle`、`ohos-skill-root-events`、`ohos-piai-empty-models`）：它们同时属于 Android 集合，是 Android 构建的一部分，文件名保持不变以免改动补丁身份。
