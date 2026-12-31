"""Assemble offline credits from checked-in license originals. No network access."""
from pathlib import Path
import argparse

ROOT = Path(__file__).resolve().parents[1]
TARGET = ROOT / "entry/src/main/resources/rawfile/notices.txt"
CREDITS = """声笺离线转写 · 模型与开源许可
内置 SenseVoiceSmall 与 Parakeet V2；其他模型由 GitHub Releases 单独提供，需下载并手动导入。另列出可选模型的来源，不表示原作者认可本应用。
模型来源与转换：k2-fsa / sherpa-onnx，https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models 。本应用选取转换后的组件、重命名或拼接为离线包，安装时原样恢复并校验。

OpenAI Whisper Base / Small（ONNX INT8），MIT，https://github.com/openai/whisper
Silero VAD（ONNX，仅 Whisper Base 包内使用），MIT，https://github.com/snakers4/silero-vad

SenseVoiceSmall，作者为阿里巴巴集团 FunAudioLLM / FunASR 团队。
原始模型：https://huggingface.co/FunAudioLLM/SenseVoiceSmall
许可与说明：https://github.com/QwenAudio/SenseVoice/blob/main/MODEL_LICENSE.md
ASLP-lab / WSYue-ASR 粤语微调版，Apache-2.0，https://huggingface.co/ASLP-lab/WSYue-ASR/tree/main/sensevoice_small_yue ，经 sherpa-onnx 转换为 ONNX INT8。

NVIDIA Parakeet TDT 0.6B V2，https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2
CC BY 4.0，https://creativecommons.org/licenses/by/4.0/ 。sherpa-onnx 从原版 NeMo 导出 ONNX 并量化为 INT8。
X90A 实验包仅供本地导入，来自 onnx-community/parakeet-tdt-0.6b-v2-ONNX，重排位置权重、拆分静态图并转换为 MindSpore Lite。

Moondream Parakeet Ultra，https://huggingface.co/moondream/parakeet-ultra ，基于 NVIDIA Parakeet TDT 0.6B v3 的架构与词表，https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3 。
经 sherpa-onnx 导出为 ONNX、INT8 量化并拆分外部权重。CC BY 4.0，https://creativecommons.org/licenses/by/4.0/ 。不暗示权利人认可本应用。

FireRedTeam / FireRedASR2-AED，https://www.modelscope.cn/models/FireRedTeam/FireRedASR2-AED ，Apache License 2.0。
转换：csukuangfj / sherpa-onnx，https://www.modelscope.cn/models/csukuangfj/FireRedASR2-AED-onnx 。仅使用编码器与 CTC 分支的 INT8 ONNX 以及词表，不含注意力解码器。

Qwen 团队 / Qwen3-ASR-0.6B，https://modelscope.cn/models/Qwen/Qwen3-ASR-0.6B ，Apache License 2.0。
转换：zengshuishui / Qwen3-ASR-onnx（https://modelscope.cn/models/zengshuishui/Qwen3-ASR-onnx ），转换工具作者 Wasser1462（https://github.com/Wasser1462/Qwen3-ASR-onnx ）。采用卷积前端、INT8 编码器与解码器、原分词器配置与词表。

以上数据由声笺按清单选取组件、规范文件路径并重封装为 .sjmodel，不改写所选组件字节。组件和权重沿用原许可，不因声笺原创代码使用 MIT 而改变。下附 Apache License 2.0 及 CC BY 4.0 全文。

FFmpeg 8.0.2 © FFmpeg developers，LGPL 2.1 或更高。https://ffmpeg.org/releases/ffmpeg-8.0.2.tar.bz2
未修改 FFmpeg 源码，静态链接。允许为自用修改库、重新链接及为调试这些修改进行逆向工程。对应源代码及重新链接步骤见随版本提供的源码包 scripts/media/README.md。
sherpa-onnx v2.0.4（k2-fsa，Apache-2.0）https://github.com/k2-fsa/sherpa-onnx
ONNX Runtime（Microsoft，MIT）https://github.com/microsoft/onnxruntime
"""
FILES = [
    "licenses/whisper.txt", "licenses/silero-vad.txt",
    "licenses/store/SenseVoiceSmall.md", "licenses/store/CC-BY-4.0.txt",
    "licenses/store/Apache-2.0.txt", "entry/src/main/cpp/media/ffmpeg/COPYING.LGPLv2.1",
    "entry/src/main/cpp/asr/LICENSE.onnxruntime", "entry/src/main/cpp/x90cpu/LICENSE.onnxruntime",
    "licenses/store/ONNXRuntime-1.16.3-ThirdPartyNotices.txt",
]

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    sections = [CREDITS]
    for name in FILES:
        sections.append(name + "\n" + (ROOT / name).read_text("utf-8-sig"))
    data = "\n\n".join(sections).encode("utf-8")
    if parser.parse_args().check:
        if TARGET.read_bytes() != data:
            raise SystemExit("Refresh notices.txt first")
    else:
        TARGET.write_bytes(data)
    print("Notices:", len(data), "bytes")
