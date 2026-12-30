"""Generate offline fixtures under scribe/.cache/media (Python 3)."""
from pathlib import Path
import struct
import wave

root = Path(__file__).resolve().parents[2] / ".cache" / "media"
root.mkdir(parents=True, exist_ok=True)


def element(key, data):
    length = len(data)
    width = next(i for i in range(1, 9) if length < (1 << (7 * i)) - 1)
    return bytes.fromhex(key) + ((1 << (7 * width)) | length).to_bytes(width, "big") + data


def uint(key, value):
    return element(key, value.to_bytes(max(1, (value.bit_length() + 7) // 8), "big"))


def audio(number, opus):
    rate = 48000 if opus else 16000
    spec = element("B5", struct.pack(">d", rate)) + uint("9F", 1) + uint("6264", 16)
    data = uint("D7", number) + uint("73C5", number) + uint("83", 2) + element("E1", spec)
    if opus:
        data += element("86", b"A_OPUS") + element("22B59C", b"eng") + element("536E", b"Voice")
        data += element("63A2", b"OpusHead" + struct.pack("<BBHIhB", 1, 1, 0, rate, 0, 0))
        data += uint("56BB", 80000000)
    else:
        data += element("86", b"A_PCM/INT/LIT") + element("22B59C", b"jpn") + element("536E", b"Dub")
    return element("AE", data)


def video():
    # A third track ID listed first: stream indices and track IDs differ.
    bitmap = struct.pack("<IiiHHIIiiII", 40, 4, 4, 1, 24, 0, 48, 0, 0, 0, 0)
    settings = element("E0", uint("B0", 4) + uint("BA", 4))
    return element("AE", uint("D7", 3) + uint("73C5", 3) + uint("83", 1) + settings
                   + element("86", b"V_MS/VFW/FOURCC") + element("63A2", bitmap))


def container(web):
    doc = b"webm" if web else b"matroska"
    header = element("1A45DFA3", element("4282", doc) + uint("4287", 4) + uint("4285", 2))
    info = element("1549A966", uint("2AD7B1", 1000000) + element("4489", struct.pack(">d", 4000)))
    tracks = element("1654AE6B", audio(1, True) if web else video() + audio(1, True) + audio(2, False))
    segment = info + tracks
    for sec in range(4):
        cluster = uint("E7", sec * 1000)
        if not web:
            cluster += element("A3", struct.pack(">BhB", 131, 0, 128) + bytes(48))
        for ms in range(0, 1000, 20):
            # A 20 ms Opus silence packet, optionally followed by PCM at +0.25.
            cluster += element("A3", struct.pack(">BhB", 129, ms, 128) + bytes.fromhex("f8fffe"))
            if not web:
                cluster += element("A3", struct.pack(">BhB", 130, ms, 128) + struct.pack("<h", 8192) * 320)
        segment += element("1F43B675", cluster)
    return header + element("18538067", segment)


(root / "voice.webm").write_bytes(container(True))
(root / "dual.mkv").write_bytes(container(False))
with wave.open(str(root / "stereo.wav"), "wb") as out:
    out.setparams((2, 2, 44100, 0, "NONE", ""))
    out.writeframes(struct.pack("<hh", 4096, 12288) * (44100 * 4))
