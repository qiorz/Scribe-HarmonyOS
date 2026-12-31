# 声笺离线转写 · Scribe for HarmonyOS

离线把录音或视频转成可以逐句回听、编辑和导出的字幕。面向 **HarmonyOS ARM64 平板和鸿蒙电脑（PC/2in1）**，使用 ArkTS / ArkUI、C++、FFmpeg 和 sherpa-onnx。

永久免费，不含广告、订阅、内购或账号登录。原创代码采用 MIT；第三方组件和模型遵守各自许可。客服与隐私请求请发至 2038148424@qq.com，不要把私人数据提交到公开工单。

[下载版本与离线模型](https://github.com/qiorz/Scribe-HarmonyOS/releases/latest) · [隐私政策](PRIVACY.md) · [最终用户协议及服务政策](https://qiorz.github.io/Scribe-HarmonyOS/user-agreement.html) · [第三方许可](NOTICE.md) · [反馈问题](https://github.com/qiorz/Scribe-HarmonyOS/issues)

## 0.2.0 · 内置中英双模型，模型从 GitHub 本地导入

本版源码可构建为**应用市场候选版**与 **GitHub 独立版**。**安装包内置 SenseVoiceSmall 与 Parakeet V2，只随包分发这两款模型**：

- **SenseVoiceSmall**：中文、粤语和中英混合识别。
- **Parakeet V2**：英语识别。
- 「智能选择」先用 SenseVoiceSmall 分段，再对疑似纯英文的片段用 Parakeet V2 复识；手动指定语言或模型仍然可用。
- GitHub 独立版不接入 AppGallery Kit 市场下载、按需模块或隐私托管服务；应用市场候选版只接入标准隐私托管/协议服务，不接入市场模型下载。两版都不申请联网权限，不自动下载模型。

### 应用市场候选版与 GitHub 独立版

| 项目 | 应用市场候选版 | GitHub 独立版 |
| --- | --- | --- |
| 隐私政策、用户协议 | 使用华为协议服务托管的协议；应用内按钮通过系统打开当前托管链接 | 随包携带本地隐私政策和用户协议文本，离线查看 |
| 首次启动 | 由华为系统展示标准化隐私声明与用户协议弹窗并记录选择；应用不自建弹窗 | 不接入 AppGallery 托管弹窗 |
| 构建方式 | `scripts/build.ps1 -HostedPrivacy`，不包含本地协议文件 | 默认 `scripts/build.ps1`，包含 `privacy.txt`、`agreement.txt` |
| 分发 | 在 AppGallery Connect 关联协议、签名并提交审核 | GitHub Releases 手动下载后签名安装 |

华为托管弹窗只在关联了协议的版本通过邀请测试或正式上架后由系统展示，侧载调试包不会出现；应用市场版应用内也不会回退显示本地协议草稿。协议文本见[最终用户协议及服务政策](AGREEMENT.md)与[隐私政策](PRIVACY.md)。

其他模型 **不在安装包内，也不通过应用市场下载**。应用内「打开 GitHub 下载更多模型」会用系统浏览器打开本仓库的 Releases 页面，由你自行下载 ZIP、解压后从本地导入：

| 模型 ZIP（0.2.0 Release） | 模型 | 解包后大小 | 许可/来源 |
| --- | --- | ---: | --- |
| `Scribe-0.2.0-base.zip` | Whisper Base（含 Silero VAD） | 161 MB | MIT |
| `Scribe-0.2.0-small.zip` | Whisper Small | 375 MB | MIT |
| `Scribe-0.2.0-parakeet-ultra.zip` | Parakeet Ultra | 672 MB | CC BY 4.0 |
| `Scribe-0.2.0-firered-ctc.zip` | FireRedASR2 CTC | 776 MB | Apache-2.0 |
| `Scribe-0.2.0-qwen3-06.zip` | Qwen3-ASR 0.6B | 987 MB | Apache-2.0 |

每个 ZIP 内含对应的 `.sjmodel`、README 和适用的许可/来源文件。`.sjmodel` 是固定清单的推理数据包，不是应用更新器；应用只接受长度和 SHA-256 匹配的模型，不接受 ZIP、任意 ONNX 或可执行代码。各包校验值见 Release 中的 `SHA256SUMS.txt`，来源与变更说明见 [NOTICE.md](NOTICE.md)。

### 下载与导入

1. 在 [Releases](https://github.com/qiorz/Scribe-HarmonyOS/releases/latest) 下载 `Scribe-0.2.0-arm64-unsigned.hap`。这是**未签名**的 Release HAP，不能直接安装；需要用自己的 HarmonyOS 开发证书、匹配包名的 Profile 和授权测试设备签名后安装，或从源码构建。
2. 首次启动会校验并解包内置的 SenseVoiceSmall 和 Parakeet V2（约 859 MiB）。等状态显示就绪后，可直接离线转写；不访问 GitHub、不联网也能使用内置模型。
3. 需要其他模型时，在浏览器打开 `https://github.com/qiorz/Scribe-HarmonyOS/releases/latest`，下载对应 ZIP 并解压。回到「模型与设备 → 模型中心」，点 **从本地导入离线模型包**，选择一个或多个 `.sjmodel`。
4. 导入后模型会保存为应用私有副本；原 ZIP 和解压文件可自行清理。移除可选模型只会删除应用内的模型副本，不影响字幕、回听音频和原件。

### 已实现功能

- 本地导入音视频，FFmpeg 解码、多音轨试听与选择，单任务或多任务队列，暂停与续转。
- 离线识别、中英分段复识、逐句回听、字幕编辑、按字数重新分句；导出 TXT、SRT 及需复核清单。
- 回听副本可设为保留、转写后删除或仅临时访问；应用私有目录保存任务、字幕、回听副本、模型和设置。
- 无麦克风、网络或存储权限申请；模型与字幕都只在本机处理。
- 宽窗左右分栏，窄窗切换；Ctrl+O 导入、Ctrl+E 导出、编辑时 Ctrl+S 保存、Esc 取消。

本版没有在线语音识别、市场下载、账号、云同步、音频录制、翻译、字幕烧录或视频编辑，也不以手机为发布目标。

## 构建与验证

开发环境：Windows、DevEco Studio 26.0.0.851 / SDK 26.0.0.105、PowerShell 7、Python 3.11+、Git。源码不包含模型权重、签名文件或大型二进制依赖。

### 1. 准备固定输入

在一个新目录（示例 `D:\ScribeAssets020`）放入以下两个原始文件，文件名保持不变：

- 本仓库 **0.2.0 Release** 的 `Scribe-0.2.0-arm64-unsigned.hap`；
- [v0.1.7 Release](https://github.com/qiorz/Scribe-HarmonyOS/releases/tag/v0.1.7) 的 `Scribe-0.1.7-ffmpeg-relink.zip`（同一版 FFmpeg 8.0.2 源码、静态库和重链接材料）。

然后在本仓库根目录执行：

```powershell
$assets = 'D:\ScribeAssets020'
python -B scripts/prepare.py $assets
python -B scripts/notices.py --check
python -B scripts/privacy.py --check
python -B scripts/agreement.py --check
& 'C:/Program Files/Huawei/DevEco Studio/tools/node/node.exe' scripts/test.mjs
./scripts/build.ps1 -Stage 'D:\ScribeBuild020' -Init -Mode release
```

`prepare.py` 只用本地文件，校验 HAP 与 FFmpeg 材料后，从 HAP 中取出内置的 SenseVoiceSmall、Parakeet V2、两份 ARM64 推理库，并从 FFmpeg 重链接材料取回四个静态库和源码包；不执行 HAP，不联网。输出是一个未签名 HAP，位于暂存目录的 `entry/build/default/outputs/default/`。

要构建使用华为托管协议的应用市场候选版，使用一个**新的**暂存目录并加 `-HostedPrivacy`：

```powershell
./scripts/build.ps1 -Stage 'D:\ScribeBuild020AppGallery' -Init -Mode release -HostedPrivacy
```

构建脚本会替换为托管版 `Privacy.ets`、删除暂存包内的 `privacy.txt` 和 `agreement.txt`，并在暂存目录写入模式标记；同一暂存目录不能混用两种模式。应用市场候选版的隐私入口调用 `privacyManager.getAppPrivacyMgmtInfo()` 取得系统托管的隐私声明和用户协议链接，再通过系统打开；首次启动的隐私声明与用户协议弹窗由华为系统负责，应用不自行实现。

发布到华为应用市场前，还需要在 AppGallery Connect 的版本信息中关联已完成的隐私政策与用户协议，并用 DevEco Studio 26 的正式上传流程构建、签名和提交。仅将 HAP 改文件名或补签旧评估包不成立。应用不再需要多模块 APP 或市场按需打包。

### 2. 可选：从上游归档重封模型

`scripts/download.ps1` 可按 `scripts/models.json` 的固定摘要下载七款模型的 sherpa-onnx 上游归档；`python -B scripts/pack.py` 可重封到 `dist/models/`，并把 SenseVoiceSmall / Parakeet V2 安装到内置资源目录。正常使用 Release 或按上文从 0.2.0 HAP 取内置模型时不需要执行这一步。

### 3. 测试与真机验证

- `scripts/test.mjs` 用 DevEco 自带 Node 24 执行 15 组回归，覆盖布局、任务恢复、字幕回听、模型路由（内置 V2 + SenseVoice 自动中英分段、旧 Base 兼容）、模型安装/移除、本地模型包选择、导出，以及双构建的协议文件与托管入口。文件选择器、市场等外部接口使用内存适配器；测试通过不代表所有设备均已验收。
- `python -B scripts/privacy.py --check`、`python -B scripts/agreement.py --check`、`python -B scripts/notices.py --check` 校验应用内文本与公开法律页面是否同步。
- **2026-12-31 真机自测**：MatePad Edge（QXS-W00，HarmonyOS 7.0.0.130，API 26，ARM64），旧 0.1.9 调试版同签名增量升级到 0.2.0，原数据保留。使用公开样本（THCHS-30 中文 15.925 秒、LibriSpeech 英文 17.28 秒）：
  - 9 项媒体/音轨预览检查全部通过，无音轨 MP4 被拒绝；
  - 智能组合 `bilingual-v2` 中文 55/55 字正确，英文 48 词仅 1 处大小写/拼写差异（`travellers` 对 `travelers`）；SenseVoiceSmall 单独英文准确率较低，Parakeet V2 与组合的英文结果一致；
  - 中文轨返回 5 条字幕、英文轨 9 条字幕，全部 `coarse=0`，无运行错误；
  - 「打开 GitHub 下载更多模型」在真机上正常拉起系统浏览器并打开本仓库 Releases。
- **2026-12-31 上架改造验证**：15 组回归和三项文本校验通过。独立调试包同签名覆盖安装后 `firstInstallTime` 未变，在 MatePad Edge 上可展开“隐私政策”和“用户协议及服务政策”；托管候选包编译成功，HAP 内不含 `privacy.txt`、`agreement.txt`，侧载调试包按钮变为“（通过系统打开）”，未启用协议托管时显示重试提示。系统首启弹窗和托管链接需在 AGC 关联协议后的邀请测试或正式版本中验证；侧载调试包不会出现该系统弹窗。
- 本次没有在 PC/2in1 真机或 ARM64 电脑上重复 0.2.0 验证；0.1.x 的电脑证据来自 x86_64 模拟器。模型安装修复、系统保存框、真实密码学或生产密钥签名仍需在正式候选上复核。

## 模型与依赖许可

- 原创代码：[MIT](LICENSE)。
- 内置模型：SenseVoiceSmall（FunASR 自定义模型许可，商用依上游澄清；WSYue 微调及转换件另核）与 Parakeet V2（CC BY 4.0）。详细署名、来源、变更与许可全文见 [NOTICE.md](NOTICE.md) 及每个模型 ZIP 内的文件。
- 可选模型：Whisper Base / Small（MIT）、Parakeet Ultra（CC BY 4.0）、FireRedASR2 CTC 与 Qwen3-ASR 0.6B（Apache-2.0）。模型 ZIP 仅随版本发布，不在 Git 仓库中。
- FFmpeg 8.0.2 为 LGPL 2.1 或更高版本，未修改源码，静态链接。0.2.0 使用与 v0.1.7 相同的 FFmpeg 8.0.2 静态库；对应源码与重链接材料见 [v0.1.7 Release](https://github.com/qiorz/Scribe-HarmonyOS/releases/tag/v0.1.7)，构建步骤见 [scripts/media/README.md](scripts/media/README.md)。允许为自用修改、替换和重新链接库，并为调试这些修改进行逆向工程。
- sherpa-onnx v2.0.4、ONNX Runtime 和 Silero VAD 的许可和第三方通知随 [NOTICE.md](NOTICE.md) 与 [应用内许可文本](entry/src/main/resources/rawfile/notices.txt) 提供。

## 隐私

转写、回听、校对、导出和模型推理均在本机完成。两版都不申请联网权限，不接入广告、行为分析或崩溃统计服务。浏览 GitHub 下载模型由系统浏览器处理；应用不会收到你的浏览数据，也不会上传音视频或字幕。

- **应用市场候选版**：隐私声明与用户协议由华为协议服务托管，应用内通过系统打开当前托管链接，首次启动由系统弹窗展示并记录选择。
- **GitHub 独立版**：应用内离线查看随包的[隐私政策](PRIVACY.md)与[最终用户协议及服务政策](AGREEMENT.md)。

## 版本记录

- **0.2.0（100011）**：内置模型改为 SenseVoiceSmall + Parakeet V2；移除 AppGallery Kit 市场下载与按需模块；GitHub 独立版改由 GitHub Releases 提供可选模型并本地导入，应用内新增 GitHub 模型入口；应用市场候选版接入华为托管隐私声明与用户协议，首次启动由系统弹窗；两版分别使用托管协议与本地协议文本。
- **0.1.7**：公开的未签 ARM64 平板构建，仅内置 Whisper Base + SenseVoice。旧版下载仍保留在 [v0.1.7 Release](https://github.com/qiorz/Scribe-HarmonyOS/releases/tag/v0.1.7)。

## 许可

本项目原创代码使用 [MIT](LICENSE)。第三方模型、库、头文件和资料遵循各自的[许可与声明](NOTICE.md)。反馈前请先移除媒体内容、文件路径及个人信息。
