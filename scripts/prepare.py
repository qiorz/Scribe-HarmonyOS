"""Recover pinned binary build inputs from two local GitHub Release assets."""
import argparse
from hashlib import file_digest
from pathlib import Path
from shutil import copyfileobj
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
HAP = "Scribe-0.1.7-arm64-unsigned.hap"
KIT = "Scribe-0.1.7-ffmpeg-relink.zip"
DIGESTS = {HAP: "f31aab154a38e1ec451664c1019159e75d0d07d2cccb6536c34c29356539c45c",
           KIT: "12b01c6e50d3292541aca55ad3aab5d6b67c1644cc022c6a6afc95cfb7e28f65"}


def install(folder):
    for name, digest in DIGESTS.items():
        with (folder / name).open("rb") as src:
            if file_digest(src, "sha256").hexdigest() != digest:
                raise ValueError(f"Unexpected SHA-256: {name}")
    inputs = {HAP: ["resources/rawfile/base.sjmodel", "libs/arm64-v8a/libsherpa-onnx-c-api.so",
                    "libs/arm64-v8a/libonnxruntime.so"],
              KIT: [".cache/media/ffmpeg-8.0.2.tar.bz2"] + [
                  f"entry/src/main/cpp/media/ffmpeg/lib/lib{n}.a"
                  for n in ("avformat", "avcodec", "avutil", "swresample")]}
    for name, files in inputs.items():
        with ZipFile(folder / name) as archive:
            for path in files:
                prefix = ("entry/src/main/" if path.startswith("resources/") else "entry/") if name == HAP else ""
                target = ROOT / (prefix + path)
                if not target.resolve().is_relative_to(ROOT):
                    raise ValueError("Refusing to write outside project")
                if target.exists():
                    with archive.open(path) as src, target.open("rb") as existing:
                        if file_digest(src,"sha256").digest() != file_digest(existing,"sha256").digest():
                            raise ValueError(f"Local changes, refusing to overwrite: {target}")
                    continue
                target.parent.mkdir(exist_ok=True, parents=True)
                with archive.open(path) as src, target.open("xb") as dst:
                    copyfileobj(src, dst, 1024 * 1024)
                print(target.relative_to(ROOT))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("assets", type=Path, help="Directory holding the unsigned HAP and FFmpeg kit")
    install(parser.parse_args().assets)
