"""Creates the codec self-test vectors bundled with the app.

The app decodes these at launch (DEBUG) and reports failures, so the vendored
zstd / LZMA decoders can be verified on-device without a Steam account.

Run: python Tools/make_codec_vectors.py
"""
import lzma
import os
import random
import struct

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, "WallpaperMobile", "Resources", "CodecVectors")


def zstd_raw_frame(payload: bytes) -> bytes:
    """Hand-built zstd frame: one last raw block, single segment, 1-byte FCS."""
    assert len(payload) < 256
    frame = bytearray()
    frame += struct.pack("<I", 0xFD2FB528)          # magic
    frame.append(0x20)                               # single segment, no checksum
    frame.append(len(payload))                       # frame content size
    header = 1 | (len(payload) << 3)                 # last block, raw, size
    frame += header.to_bytes(3, "little")
    frame += payload
    return bytes(frame)


def main():
    os.makedirs(OUT, exist_ok=True)
    random.seed(11)
    payload = (b"WallpaperMobile codec vector. " * 40) + bytes(
        random.getrandbits(8) for _ in range(2048)
    )
    with open(os.path.join(OUT, "vector.bin"), "wb") as f:
        f.write(payload)

    filters = [{"id": lzma.FILTER_LZMA1, "dict_size": 1 << 20, "lc": 3, "lp": 0, "pb": 2}]
    stream = lzma.compress(payload, format=lzma.FORMAT_RAW, filters=filters)
    with open(os.path.join(OUT, "vector.lzma"), "wb") as f:
        f.write(stream)
    props = bytes([(2 * 5 + 0) * 9 + 3]) + (1 << 20).to_bytes(4, "little")
    with open(os.path.join(OUT, "vector.props"), "w", encoding="utf-8") as f:
        f.write(props.hex())

    zframe = zstd_raw_frame(b"WallpaperMobile zstd vector\n" * 2)
    with open(os.path.join(OUT, "vector.zst"), "wb") as f:
        f.write(zframe)

    print("payload", len(payload), "lzma", len(stream), "zstd", len(zframe))
    print("expected sha1-relevant sizes:", len(payload), len(b"WallpaperMobile zstd vector\n" * 2))


if __name__ == "__main__":
    main()