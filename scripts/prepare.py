"""Recover pinned binary inputs from the published 0.2.0 HAP and the fixed v0.1.7 FFmpeg kit."""
import argparse
from hashlib import file_digest
from pathlib import Path
from shutil import copyfileobj
from tempfile import NamedTemporaryFile
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
HAP = "Scribe-0.2.0-arm64-unsigned.hap"
KIT = "Scribe-0.1.7-ffmpeg-relink.zip"
DIGESTS = {HAP: "f6fbf47ce18cd40299c6d36c2516c39b82c1bd825f8e1acfad091a111995b011",
           KIT: "12b01c6e50d3292541aca55ad3aab5d6b67c1644cc022c6a6afc95cfb7e28f65"}
# 0.2.0 bundles only these two models; the others are imported separately from GitHub Releases.
MODELS = {"sensevoice": (237431441, "f33dcac82a818fd7cb3a6f1c6518212176f94ed27d58944979288212bb89adc6"),
          "parakeet-v2": (661329245, "72725b59dfeb1e4d5a3faa126a9cf104443df3d1f0834edb71fe8ebad6eb4d27")}


def check_model(path, kind):
    size, digest = MODELS[kind]
    with path.open("rb") as src:
        if path.stat().st_size != size or file_digest(src, "sha256").hexdigest() != digest:
            raise ValueError(f"Unexpected {kind} size or SHA-256: {path}")


def install_models(folder):
    for kind in MODELS:
        target = ROOT / "entry/src/main/resources/rawfile" / f"{kind}.sjmodel"
        if not target.resolve().is_relative_to(ROOT):
            raise ValueError("Refusing to write outside project")
        source = next((p for p in (folder / f"{kind}.sjmodel", ROOT / "dist/models" / f"{kind}.sjmodel", target)
                       if p.is_file()), None)
        if source is None:
            raise FileNotFoundError(f"Provide {kind}.sjmodel in {folder} or dist/models")
        check_model(source, kind)
        if target.exists():
            if target.resolve() != source.resolve():
                check_model(target, kind)
            continue
        target.parent.mkdir(exist_ok=True, parents=True)
        with NamedTemporaryFile(dir=target.parent, delete=False) as temp:
            tmp = Path(temp.name)
        try:
            with source.open("rb") as src, tmp.open("wb") as dst:
                copyfileobj(src, dst, 1024 * 1024)
            check_model(tmp, kind)
            tmp.rename(target)
            print(target.relative_to(ROOT))
        finally:
            tmp.unlink(missing_ok=True)


def install(folder):
    for name, digest in DIGESTS.items():
        with (folder / name).open("rb") as src:
            if file_digest(src, "sha256").hexdigest() != digest:
                raise ValueError(f"Unexpected SHA-256: {name}")
    inputs = {HAP: ["resources/rawfile/sensevoice.sjmodel", "resources/rawfile/parakeet-v2.sjmodel",
                    "libs/arm64-v8a/libsherpa-onnx-c-api.so", "libs/arm64-v8a/libonnxruntime.so"],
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
                        if file_digest(src, "sha256").digest() != file_digest(existing, "sha256").digest():
                            raise ValueError(f"Local changes, refusing to overwrite: {target}")
                    continue
                target.parent.mkdir(exist_ok=True, parents=True)
                with archive.open(path) as src, target.open("xb") as dst:
                    copyfileobj(src, dst, 1024 * 1024)
                print(target.relative_to(ROOT))
    for kind in MODELS:
        check_model(ROOT / "entry/src/main/resources/rawfile" / f"{kind}.sjmodel", kind)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("assets", type=Path, help="0.2.0 unsigned HAP and v0.1.7 FFmpeg relink kit")
    install(parser.parse_args().assets)
