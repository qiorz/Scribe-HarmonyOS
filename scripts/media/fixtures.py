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


def short_aac(rate, length, config):
    # Full silent AAC-LC frames followed by a partial presentation interval.
    # The decoder still returns 1024 samples for that last packet. No encoder needed.
    def box(key, data):
        return struct.pack(">I4s", len(data) + 8, key) + data

    def u32(*values):
        return struct.pack(">" + "I" * len(values), *values)

    full, tail = divmod(length, 1024)
    assert full and tail
    count = full + 1
    silence = bytes.fromhex("01182007")  # mono single-channel element, zero bands, END
    ftyp = box(b"ftyp", b"isom" + u32(0) + b"isommp42")
    mdat = box(b"mdat", silence * count)
    # MPEG-4 Audio, AAC-LC mono. AudioSpecificConfig selects the sample rate.
    esds = box(b"esds", u32(0) + bytes.fromhex(
        f"0319000100 041140150000000000800000008000 0502{config} 060102"))
    audio = box(b"mp4a", bytes(6) + struct.pack(">HIIHHII", 1, 0, 0, 1, 16, 0, rate << 16) + esds)
    stbl = box(b"stbl", box(b"stsd", u32(0, 1) + audio)
               + box(b"stts", u32(0, 2, full, 1024, 1, tail))
               + box(b"stsc", u32(0, 1, 1, count, 1))
               + box(b"stsz", u32(0, len(silence), count))
               + box(b"stco", u32(0, 1, len(ftyp) + 8)))
    dinf = box(b"dinf", box(b"dref", u32(0, 1) + box(b"url ", u32(1))))
    minf = box(b"minf", box(b"smhd", u32(0, 0)) + dinf + stbl)
    hdlr = box(b"hdlr", u32(0, 0) + b"soun" + bytes(13))
    mdia = box(b"mdia", box(b"mdhd", u32(0, 0, 0, rate, length, 0x55C40000)) + hdlr + minf)
    matrix = u32(65536, 0, 0, 0, 65536, 0, 0, 0, 1 << 30)
    tkhd = box(b"tkhd", u32(3, 0, 0, 1, 0, length, 0, 0, 0, 1 << 24) + matrix + bytes(8))
    mvhd = box(b"mvhd", u32(0, 0, 0, rate, length, 65536, 1 << 24, 0, 0) + matrix + bytes(24) + u32(2))
    return ftyp + mdat + box(b"moov", mvhd + box(b"trak", tkhd + mdia))


(root / "short-tail.m4a").write_bytes(short_aac(16000, 47 * 1024 + 16, "1408"))
(root / "resample-tail.m4a").write_bytes(short_aac(44100, 132741, "1208"))


def crc(data, width, polynomial):
    value = 0
    for byte in data:
        value ^= byte << (width - 8)
        for _ in range(8):
            value = (value << 1) ^ (polynomial if value >> (width - 1) else 0)
            value &= (1 << width) - 1
    return value


def long_flac():
    # Synthetic 44.1 kHz stereo; constant subframes, no external encoder.
    blocks, tail = 2391, 2090
    count = blocks * 4096 + tail
    info = struct.pack(">HH6xQ16x", 4096, 4096, (44100 << 44) | (1 << 41) | (15 << 36) | count)
    data = bytearray(b"fLaC\x80\x00\x00\x22" + info)
    for index in range(blocks + 1):
        last = index == blocks
        header = bytes([0xff, 0xf8, 0x79 if last else 0xc9, 0x18]) + chr(index).encode("utf-8")
        if last:
            header += struct.pack(">H", tail - 1)
        frame = header + bytes([crc(header, 8, 0x07)])
        frame += struct.pack(">BhBh", 0, 8192, 0, 8192)
        data += frame + struct.pack(">H", crc(frame, 16, 0x8005))
    return data


clean = long_flac()
(root / "clean.flac").write_bytes(clean)
(root / "suffix.flac").write_bytes(clean + b"not another audio frame" * 3)
(root / "bad-crc.flac").write_bytes(clean[:-1] + bytes([clean[-1] ^ 1]))
(root / "missing-frame.flac").write_bytes(clean[:-18])
