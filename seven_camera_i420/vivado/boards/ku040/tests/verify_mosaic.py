"""Independent host-side reference for tests/mosaic_tb.sv. Run in scratch directory."""
import struct
from pathlib import Path

wire = Path("records.bin").read_bytes()
assert len(wire) == 3109 * 1024
stream = bytearray()
for idx in range(3109):
    record = wire[idx * 1024:(idx + 1) * 1024]
    head = struct.unpack_from("<4sIIHH", record)
    payload = min(1008, 3133440 - len(stream))
    assert head == (b"PCR1", 0, len(stream), payload, int(idx == 3108)), head
    assert not any(record[16 + payload:])
    stream.extend(record[16:16 + payload])

# Rasterize four tiles independently from the hardware's address generator.
expected = bytearray([16]) * (1920 * 1080) + bytearray([128]) * (3133440 - 1920 * 1080)
for camera, (left, top) in enumerate([(160, 30), (1120, 30), (160, 570), (1120, 570)]):
    for plane, (offset, stride) in enumerate([(0, 1920), (2088960, 960), (2611200, 960)]):
        div = 1 if plane == 0 else 2
        width = 320 // div
        for y in range(240 // div):
            start = offset + (top // div + 2 * y) * stride + left // div
            seed = y * width + (camera * 23 if plane == 0 else camera * 11 + (73 if plane == 1 else 159))
            line = bytes(((seed + x // 2) & 255) for x in range(width * 2))
            for pos in (start, start + stride):
                expected[pos:pos + len(line)] = line
assert stream == expected, next((k, a, b) for k, (a,b) in enumerate(zip(stream, expected)) if a != b)
print(f"PASS all {len(stream):,} I420 bytes, all four tiles, Y/U/V, matte, padding and 3,109 PCR1 headers")
