# 第三方组件与权重

MIT 仅覆盖 qiorz 的原创代码。下列名称仅用于说明来源，并不代表原作者或机构认可、赞助声笺。

## 应用组件

- [FFmpeg 8.0.2](https://ffmpeg.org/releases/ffmpeg-8.0.2.tar.bz2)，© FFmpeg developers，[LGPL 2.1 或更高](entry/src/main/cpp/media/ffmpeg/COPYING.LGPLv2.1)。未修改库源码；关闭 GPL、nonfree、version3 和网络，静态链接 avformat、avcodec、avutil、swresample。同版本 Release 附对应源码及可替换库，与此仓库的应用源码、[重链接说明](scripts/media/README.md)配套。允许为自用修改和重链接，以及为调试修改而逆向工程。
- [sherpa-onnx v2.0.4](https://github.com/k2-fsa/sherpa-onnx/releases/tag/v2.0.4) · [Apache-2.0](entry/src/main/cpp/asr/LICENSE.sherpa-onnx)；[ONNX Runtime](https://github.com/microsoft/onnxruntime) · [MIT](entry/src/main/cpp/asr/LICENSE.onnxruntime) · [C/C++ API](entry/src/main/cpp/x90cpu/LICENSE.onnxruntime) · [第三方通知](licenses/store/ONNXRuntime-1.16.3-ThirdPartyNotices.txt)。
- 内置 [OpenAI Whisper Base](https://github.com/openai/whisper)（ONNX INT8）及基于 Base 浮点编码器改写并转换的实验探针：[MIT](licenses/whisper.txt)。[Silero VAD](https://github.com/snakers4/silero-vad)：[MIT](licenses/silero-vad.txt)。

## 离线模型包

上游转换与归档：[k2-fsa / sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models)。声笺选择推理组件、词表与配置，必要时规范文件名，按固定顺序重新封装为 .sjmodel，不修改组件内容。保留原作者声明与免责，未额外限制 CC BY 许可权利。

- SenseVoiceSmall，作者为阿里巴巴集团 FunAudioLLM / FunASR 团队。原版 https://huggingface.co/FunAudioLLM/SenseVoiceSmall · FunASR Model License v1.1 https://github.com/QwenAudio/SenseVoice/blob/main/MODEL_LICENSE.md 。采用 ASLP-lab / WSYue-ASR 粤语微调版本（Apache-2.0）：https://huggingface.co/ASLP-lab/WSYue-ASR/tree/e66539c2ae7b1237f38c7bbf40bf17844e9b2465/sensevoice_small_yue · [原许可与澄清](licenses/store/SenseVoiceSmall.md) · [Apache-2.0](licenses/store/Apache-2.0.txt) · [来源](licenses/store/sensevoice/README.md)。
- Whisper Small — Copyright (c) 2022 OpenAI. MIT. https://github.com/openai/whisper#license · [许可](licenses/whisper.txt)。
- NVIDIA Parakeet TDT 0.6B V2, trained by NVIDIA. https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2 · CC BY 4.0 https://creativecommons.org/licenses/by/4.0/ · [原包说明](licenses/store/parakeet-v2/README.md)。
- Moondream Parakeet Ultra, post-trained by Moondream using NVIDIA Parakeet TDT 0.6B v3 architecture and tokenizer. https://huggingface.co/moondream/parakeet-ultra · https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3 · CC BY 4.0 https://creativecommons.org/licenses/by/4.0/ · [原包说明](licenses/store/parakeet-ultra/README.md)。

[CC BY 4.0 全文](licenses/store/CC-BY-4.0.txt) · [应用内许可文本](entry/src/main/resources/rawfile/notices.txt)。仓库内其他模型的名称、导入适配代码与来源记录不表示其权重随此版本发布。
