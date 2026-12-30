# 声笺 · Scribe for HarmonyOS

离线把录音或视频转成可以逐句回听、编辑和导出的字幕。面向 **HarmonyOS ARM64 平板**，使用 ArkTS / ArkUI、C++、FFmpeg 和 sherpa-onnx。

[下载版本与离线模型](https://github.com/qiorz/Scribe-HarmonyOS/releases/latest) · [隐私政策](PRIVACY.md) · [第三方许可](NOTICE.md) · [反馈问题](https://github.com/qiorz/Scribe-HarmonyOS/issues)

## 开始使用

1. 在 Releases 下载 `Scribe-0.1.7-arm64-unsigned.hap`。这是**未签名**的独立 Release 构建，不是可直接点击安装的应用市场包。需要用自己的 HarmonyOS 开发证书、匹配包名的 Profile 和授权测试设备签名安装；也可按下文从源码构建。不同签名无法直接覆盖已有应用，切勿为试装而卸载未备份的旧版本。
2. 首次启动会校验和解包内置的 Whisper Base + Silero VAD。即使不下载其他模型，也能离线转写。
3. 在工作台选择本机音视频，确认音轨、语言和模型，点击「开始队列」。可暂停和续转，按时间回听、编辑字幕、调整每句词数，最后导出 SRT 和 TXT。自动识别及时间戳可能出错，请校对后使用。
4. 「模型与设备 → 导入音频」默认只保存所选音轨的本地副本（约 110 MiB/小时），也可以转写后删除或仅临时访问。若副本不可用且系统授权已失效，请重新关联同一原件。

## 可选离线模型

从 [Releases](https://github.com/qiorz/Scribe-HarmonyOS/releases/latest) 单独下载需要的 ZIP。**先解压**，再打开「模型与设备 → 模型中心 → 导入离线包」，选中 `.sjmodel`。不要直接导入 ZIP 或任意 ONNX。应用按内置清单验证大小和 SHA-256。

| 压缩包名称中的标识 | 模型 | 适用场景 | 解包后约 |
| --- | --- | --- | ---: |
| `sensevoice` | SenseVoiceSmall · WSYue-ASR 微调 | 中文、粤语、中英混合等 | 226 MiB |
| `small` | Whisper Small | 多语言 | 358 MiB |
| `parakeet-v2` | Parakeet TDT V2 | 英文 | 631 MiB |
| `parakeet-ultra` | Parakeet Ultra | 英文，另一模型版本 | 641 MiB |

导入后会有独立的本地模型副本，导入成功后可以自行清理外部压缩包和解压文件。模型的许可与代码不同，详见包内声明。GitHub 独立版不连接模型托管服务；只有另行打包并通过市场分发的版本才提供市场获取入口。未附带 FireRed、Qwen3-ASR 和 X90A 实验权重，不代表这些包可任意再分发。

## 从源码构建 0.1.7

在 Windows 上安装 DevEco Studio（本项目使用 SDK 26，兼容版本 6.0.0 / API 20）、PowerShell 7、Python 3.11+ 和 Git。推荐先检出发行标签。源码仓库不包含签名文件、用户录音、可选模型和大型构建依赖。

```powershell
git clone --branch v0.1.7 https://github.com/qiorz/Scribe-HarmonyOS.git
Set-Location Scribe-HarmonyOS
$assets = 'D:\ScribeAssets'
# 从本版本 Releases 将未签名 HAP 和 Scribe-0.1.7-ffmpeg-relink.zip 存入 $assets
python -B scripts/prepare.py $assets
python -B scripts/store/notices.py --check
& 'C:/Program Files/Huawei/DevEco Studio/tools/node/node.exe' scripts/test.mjs
# 使用一个全新、纯英文且无空格的工程外目录
./scripts/build.ps1 -Stage 'D:\ScribeBuild017' -Init -Mode release
```

`prepare.py` 只读取本地文件。它校验两个发行附件，取回内置基础模型、两份官方 ARM64 推理库、FFmpeg 静态库和对应源码，不运行 HAP。不会覆盖内容不同的本地文件。默认 DevEco 安装目录可用 `DEVECO_HOME` 指定。构建输出位于暂存目录的 `entry/build/default/outputs/default/`。后续同步去掉 `-Init`，需要干净重编时加 `-Clean`。

如需调试，在 DevEco Studio 打开暂存工程，配置自己的签名，再用 `-Mode debug` 构建。请勿提交证书、私钥或个人调试配置。修改业务代码请在源码仓库进行，暂存工程会被同步覆盖。

- **重新链接 FFmpeg：** 同一 Release 的 `ffmpeg-relink.zip` 包含 FFmpeg 8.0.2 对应源码和四个静态库。运行准备脚本后，按[媒体构建说明](scripts/media/README.md)替换库，或用自己的兼容构建覆盖 `entry/src/main/cpp/media/ffmpeg/lib/`，然后重新运行构建脚本加 `-Clean`。可自行修改、重链接，并为调试这些修改进行逆向工程。
- **依赖来源：** [推理运行库](scripts/asr/fetch.py) · [模型上游与校验清单](scripts/models.json) · [模型封装](scripts/pack.py) · [市场模块说明](scripts/store/MODULES.md)。打包工具支持的模型多于实际发布的附件；请自行复核上游许可与用途。
- **测试：** 单元回归使用 DevEco 的 Node（需支持 `stripTypeScriptTypes`），包括字幕布局、任务恢复、回听、模型依赖和市场事件模拟。测试通过不代表所有设备或应用市场链路都完成验证。

## 许可

本项目原创代码使用 [MIT](LICENSE)。第三方模型、库、头文件和资料遵循各自的[许可与声明](NOTICE.md)。如要反馈问题，请先移除媒体内容、文件路径及个人信息。
