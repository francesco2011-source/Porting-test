"""PPM (P6) or PNG → PNG, without dependencies."""
import struct, sys, zlib
src, dst = sys.argv[1], sys.argv[2]
data = open(src, "rb").read()
if data[:8] == b"\x89PNG\r\n\x1a\n":
    open(dst, "wb").write(data); sys.exit(0)
parts, i = [], 2
while len(parts) < 3:
    while data[i:i + 1].isspace(): i += 1
    if data[i:i + 1] == b"#":
        while data[i:i + 1] != b"\n": i += 1
        continue
    j = i
    while not data[j:j + 1].isspace(): j += 1
    parts.append(int(data[i:j])); i = j
i += 1
w, h, mx = parts
px = data[i:i + w * h * 3]
raw = b"".join(b"\0" + px[y * w * 3:(y + 1) * w * 3] for y in range(h))
def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
open(dst, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))
