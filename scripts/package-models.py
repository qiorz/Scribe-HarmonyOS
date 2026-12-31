"""Package the optional models for GitHub Releases. Models stay outside Git."""
import argparse
import hashlib
import json
import re
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
VERSION = "0.2.0"
MODELS = {
    "base": {
        "title": "Whisper Base（含 Silero VAD）",
        "license": "MIT（Whisper）/ MIT（Silero VAD）",
        "notices": "Whisper Base by OpenAI, MIT; Silero VAD by Silero Team, MIT. ONNX INT8 export by k2-fsa / sherpa-onnx.",
        "files": ["licenses/whisper.txt", "licenses/silero-vad.txt"],
        "upstream": None,
    },
    "small": {
        "title": "Whisper Small",
        "license": "MIT",
        "notices": "Whisper Small by OpenAI, MIT. ONNX INT8 export by k2-fsa / sherpa-onnx.",
        "files": ["licenses/whisper.txt"],
        "upstream": None,
    },
    "parakeet-ultra": {
        "title": "Parakeet Ultra",
        "license": "CC BY 4.0",
        "notices": "Moondream Parakeet Ultra, post-trained by Moondream using NVIDIA Parakeet TDT 0.6B v3 architecture and tokenizer. CC BY 4.0; no endorsement by upstream authors.",
        "files": ["licenses/store/CC-BY-4.0.txt", "licenses/store/Apache-2.0.txt"],
        "upstream": "licenses/store/parakeet-ultra/README.md",
    },
    "firered-ctc": {
        "title": "FireRedASR2 CTC",
        "license": "Apache-2.0",
        "notices": "FireRedTeam / FireRedASR2-AED, Apache-2.0; ONNX/CTC conversion by csukuangfj / sherpa-onnx. Encoder + CTC branch and vocabulary only; no attention decoder.",
        "files": ["licenses/store/Apache-2.0.txt"],
        "upstream": "licenses/store/firered-ctc/README.md",
    },
    "qwen3-06": {
        "title": "Qwen3-ASR 0.6B",
        "license": "Apache-2.0",
        "notices": "Qwen3-ASR-0.6B by Qwen team, Apache-2.0; ONNX conversion by zengshuishui, converter by Wasser1462. Conv frontend, INT8 encoder/decoder and tokenizer.",
        "files": ["licenses/store/Apache-2.0.txt"],
        "upstream": "licenses/store/qwen3-06/README.md",
    },
}


def parse_pins():
    text = (ROOT / "entry/src/main/cpp/packs.inc").read_text(encoding="ascii")
    result = {}
    for line in text.splitlines():
        if line.startswith("//"):
            continue
        match = re.fullmatch(r'\{"([a-z0-9-]+)","([a-f0-9]{64})",\{(.+)\}\},', line)
        if not match:
            raise SystemExit("Malformed packs.inc")
        kind, digest, entries = match.groups()
        sizes = re.findall(r'\{"[^"\n]+",(\d+)\}', entries)
        result[kind] = (sum(map(int, sizes)), digest)
    return result


def add(zf, name, data):
    info = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
    info.compress_type = ZIP_DEFLATED
    info.external_attr = 0o644 << 16
    zf.writestr(info, data, compress_type=ZIP_DEFLATED, compresslevel=6)


def build(kind, pin, out):
    size, digest = pin
    source = ROOT / "dist/models" / f"{kind}.sjmodel"
    if source.stat().st_size != size:
        raise SystemExit(f"Unexpected size for {kind}")
    with source.open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != digest:
            raise SystemExit(f"Unexpected SHA-256 for {kind}")
    meta = MODELS[kind]
    asset = out / f"Scribe-{VERSION}-{kind}.zip"
    readme = "\n".join([
        meta["title"],
        "=" * len(meta["title"]),
        "",
        f"声笺离线转写 {VERSION} 可选模型包（不是应用安装包，也不是内置模型）。",
        "",
        "使用方法：",
        "1. 先解压本 ZIP。",
        "2. 打开「模型与设备 → 模型中心 → 从本地导入离线模型包」。",
        "3. 选择 .sjmodel 文件。应用会按内置长度与 SHA-256 清单校验；不要直接选择 ZIP。",
        "4. 导入成功后，可在「识别」里选择该模型，或按任务语言使用。",
        "",
        f"解包后文件: {kind}.sjmodel ({size:,} bytes)",
        f"SHA-256: {digest}",
        f"许可: {meta['license']}",
        "",
        meta["notices"],
        "",
        "本包只包含推理数据，不包含可执行代码。模型权重沿用原许可，不因声笺原创代码使用 MIT 而改变；详见随附 licenses 与 upstream 目录，以及项目根目录 NOTICE.md。",
        "",
        "上游转换与归档：https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models",
        "项目主页：https://github.com/qiorz/Scribe-HarmonyOS",
        "",
    ]).encode("utf-8")
    with ZipFile(asset, "w", ZIP_DEFLATED, allowZip64=True) as zf:
        add(zf, "README.txt", readme)
        with source.open("rb") as f:
            data = f.read()
        add(zf, f"{kind}.sjmodel", data)
        for rel in meta["files"]:
            add(zf, rel, (ROOT / rel).read_bytes())
        if meta["upstream"]:
            add(zf, "upstream/README.md", (ROOT / meta["upstream"]).read_bytes())
    print(f"{asset.name} {asset.stat().st_size} bytes")
    return asset


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--models", nargs="+", default=list(MODELS), choices=list(MODELS))
    args = parser.parse_args()
    out = args.out.absolute()
    if out.exists() and any(out.iterdir()):
        raise SystemExit("Output directory must be new or empty")
    out.mkdir(parents=True, exist_ok=True)
    pins = parse_pins()
    manifest = []
    for kind in args.models:
        asset = build(kind, pins[kind], out)
        manifest.append(hashlib.sha256(asset.read_bytes()).hexdigest() + "  " + asset.name)
    print(json.dumps({"out": str(out), "models": args.models}, ensure_ascii=False))


if __name__ == "__main__":
    main()
