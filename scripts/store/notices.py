"""Assemble offline credits from checked-in license originals. No network access."""
from pathlib import Path
import argparse

ROOT = Path(__file__).resolve().parents[2]
TARGET = ROOT / "entry/src/main/resources/rawfile/notices.txt"
CREDITS = """声笺 · 模型与开源许可
以下列出内置组件及可选模型的来源，不表示全部随应用分发，也不表示原作者认可本应用。
模型来源与转换：k2-fsa / sherpa-onnx，https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models 。本应用选取转换后的组件、重命名或拼接为离线包，安装时原样恢复并校验。

OpenAI Whisper Base / Small（ONNX INT8）及由 Base 改写 Softmax、转换而来的实验探针，MIT，https://github.com/openai/whisper
Silero VAD（ONNX），MIT，https://github.com/snakers4/silero-vad

SenseVoiceSmall，作者为阿里巴巴集团 FunAudioLLM / FunASR 团队。
原始模型：https://huggingface.co/FunAudioLLM/SenseVoiceSmall
许可与说明：https://github.com/QwenAudio/SenseVoice/blob/main/MODEL_LICENSE.md
ASLP-lab / WSYue-ASR 粤语微调版，Apache-2.0，https://huggingface.co/ASLP-lab/WSYue-ASR/tree/main/sensevoice_small_yue ，经 sherpa-onnx 转换为 ONNX INT8。

NVIDIA Parakeet TDT 0.6B V2，https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2
CC BY 4.0，https://creativecommons.org/licenses/by/4.0/ 。sherpa-onnx 从原版 NeMo 导出 ONNX 并量化为 INT8。
X90A 实验包仅供本地导入，来自 onnx-community/parakeet-tdt-0.6b-v2-ONNX，重排位置权重、拆分静态图并转换为 MindSpore Lite。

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
