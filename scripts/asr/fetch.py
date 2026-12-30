"""Install the pinned official sherpa-onnx HarmonyOS package (Python 3.9+)."""
import hashlib
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / ".cache/asr/dist.tar.bz2"
URL = "https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.4/sherpa-onnx-v2.0.4-ohos-arm64-v8a.tar.bz2"
SHA256 = "76797761b83b40d55b87dccd3a06be3e3482b3dc3e6a0383cb8fe722b76b063e"
LIBS = ROOT / "entry/libs/arm64-v8a"
HEADERS = ROOT / "entry/src/main/cpp/asr/include"


def valid():
    return CACHE.is_file() and hashlib.sha256(CACHE.read_bytes()).hexdigest() == SHA256


if not valid():
    CACHE.parent.mkdir(parents=True, exist_ok=True)
    with urllib.request.urlopen(URL, timeout=90) as response:
        CACHE.write_bytes(response.read())
    if not valid():
        raise RuntimeError("Unexpected SHA256 for sherpa-onnx OHOS archive")

with tarfile.open(CACHE, "r:bz2") as archive:
    for member, destination in [("lib/libonnxruntime.so", LIBS),
                                ("lib/libsherpa-onnx-c-api.so", LIBS),
                                ("include/sherpa-onnx/c-api/c-api.h", HEADERS)]:
        target = destination / member.split("/", 1)[1]
        target.parent.mkdir(parents=True, exist_ok=True)
        with archive.extractfile("sherpa-onnx-v2.0.4-ohos-arm64-v8a/" + member) as src:
            data = src.read()
        if not target.is_file() or target.read_bytes() != data:
            target.write_bytes(data)
        print(target)
