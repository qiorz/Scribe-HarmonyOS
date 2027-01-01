# 第三方组件与权重

MIT 仅覆盖 qiorz 的原创代码。下列名称仅用于说明来源，并不代表原作者或机构认可、赞助声笺。

## 应用组件

- [FFmpeg 8.0.2](https://ffmpeg.org/releases/ffmpeg-8.0.2.tar.bz2)，© FFmpeg developers，[LGPL 2.1 或更高](entry/src/main/cpp/media/ffmpeg/COPYING.LGPLv2.1)。未修改库源码；关闭 GPL、nonfree、version3 和网络，静态链接 avformat、avcodec、avutil、swresample。0.2.3 使用与 [v0.1.7 固定依赖附件](https://github.com/qiorz/Scribe-HarmonyOS/releases/tag/v0.1.7)相同的 FFmpeg 8.0.2 静态库；该附件提供对应源码与可替换库，本仓库提供 0.2.3 应用源码和[重链接说明](scripts/media/README.md)。允许为自用修改和重链接，以及为调试修改而逆向工程。
- [sherpa-onnx v2.0.4](https://github.com/k2-fsa/sherpa-onnx/releases/tag/v2.0.4) · [Apache-2.0](entry/src/main/cpp/asr/LICENSE.sherpa-onnx)；[ONNX Runtime](https://github.com/microsoft/onnxruntime) · [MIT](entry/src/main/cpp/asr/LICENSE.onnxruntime) · [C/C++ API](entry/src/main/cpp/x90cpu/LICENSE.onnxruntime) · [第三方通知](licenses/store/ONNXRuntime-1.16.3-ThirdPartyNotices.txt)。
- [Silero VAD](https://github.com/snakers4/silero-vad)：[MIT](licenses/silero-vad.txt)，以原始 ONNX 字节独立内置为 vad.sjmodel（来自 sherpa-onnx 的 asr-models），不依赖 Whisper Base。[OpenAI Whisper](https://github.com/openai/whisper) 的 MIT 许可见 [licenses/whisper.txt](licenses/whisper.txt)。

## 离线模型包

0.2.3 初装内置 SenseVoiceSmall 与 Parakeet V2。Whisper Base、Whisper Small、Parakeet Ultra、FireRedASR2 CTC、Qwen3-ASR 0.6B 和麒麟 X90A 的 Parakeet V2 实验加速包作为单独的模型 ZIP 放在 [GitHub Releases](https://github.com/qiorz/Scribe-HarmonyOS/releases/latest)，由用户浏览下载、解压后从本地导入；应用自身不联网下载，也不通过应用市场按需分发。

上游转换与归档：[k2-fsa / sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models)。声笺选择推理组件、词表与配置，必要时规范文件名，按固定顺序重新封装为 .sjmodel，不修改组件内容。保留原作者声明与免责，不额外限制 CC BY 许可权利。

- SenseVoiceSmall，作者为阿里巴巴集团 FunAudioLLM / FunASR 团队。原版 https://huggingface.co/FunAudioLLM/SenseVoiceSmall · FunASR Model License v1.1 https://github.com/QwenAudio/SenseVoice/blob/main/MODEL_LICENSE.md 。采用 ASLP-lab / WSYue-ASR 粤语微调版本（Apache-2.0）：https://huggingface.co/ASLP-lab/WSYue-ASR/tree/e66539c2ae7b1237f38c7bbf40bf17844e9b2465/sensevoice_small_yue · [原许可与澄清](licenses/store/SenseVoiceSmall.md) · [Apache-2.0](licenses/store/Apache-2.0.txt) · [来源](licenses/store/sensevoice/README.md)。
- Whisper Base / Whisper Small — Copyright (c) 2022 OpenAI. MIT. https://github.com/openai/whisper#license · [许可](licenses/whisper.txt)。Base 包另含 Silero VAD。
- NVIDIA Parakeet TDT 0.6B V2, trained by NVIDIA. https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2 · CC BY 4.0 https://creativecommons.org/licenses/by/4.0/ · 由 sherpa-onnx 从原版 NeMo 导出 ONNX 并量化为 INT8 · [转换说明](licenses/store/parakeet-v2/README.md)。
- X90A 实验加速包同样基于 NVIDIA Parakeet TDT 0.6B V2，使用 [onnx-community 导出版本](https://huggingface.co/onnx-community/parakeet-tdt-0.6b-v2-ONNX/tree/880229804d73bb700be355a7e4f7b294a4df3d2b/onnx)，声笺重排位置权重、拆分静态图，转换为 MindSpore Lite 格式，并单独存放归一化参数。沿用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。
- Moondream Parakeet Ultra, post-trained by Moondream using NVIDIA Parakeet TDT 0.6B v3 architecture and tokenizer. https://huggingface.co/moondream/parakeet-ultra · https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3 · CC BY 4.0 https://creativecommons.org/licenses/by/4.0/ · [原包说明](licenses/store/parakeet-ultra/README.md)。
- FireRedTeam [FireRedASR2-AED](https://www.modelscope.cn/models/FireRedTeam/FireRedASR2-AED)，[csukuangfj 的 ONNX 版本](https://www.modelscope.cn/models/csukuangfj/FireRedASR2-AED-onnx)，Apache-2.0。仅取编码器及 CTC 分支 INT8 图和词表，不含注意力解码器。[转换说明](licenses/store/firered-ctc/README.md)。
- Qwen 团队 [Qwen3-ASR-0.6B](https://modelscope.cn/models/Qwen/Qwen3-ASR-0.6B) 与 [zengshuishui 的 ONNX 版本](https://modelscope.cn/models/zengshuishui/Qwen3-ASR-onnx)，Apache-2.0。使用转换版卷积前端、INT8 编码器和解码器及分词器，转换脚本作者 Wasser1462。[转换说明](licenses/store/qwen3-06/README.md) · [Apache-2.0 全文](licenses/store/Apache-2.0.txt)。

[CC BY 4.0 全文](licenses/store/CC-BY-4.0.txt) · [Apache-2.0 全文](licenses/store/Apache-2.0.txt) · [应用内许可文本](entry/src/main/resources/rawfile/notices.txt)。

源码仓库包含小型 Silero VAD、模型导入适配代码与来源记录，不包含大型识别模型权重；可选模型通过 Releases 及各自随附许可提供。
