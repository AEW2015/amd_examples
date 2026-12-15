"""Check a synthetic I420 frame against saved Ethernet bytes and host DMA slots."""
import argparse
import gzip
from hashlib import sha256
from pathlib import Path
from struct import Struct, pack
from zlib import crc32

ETHERNET = bytes.fromhex("55 55 55 55 55 55 55 d5 ff ff ff ff ff ff 02 00 00 00 00 a1 88 b7")
PCR1 = Struct("<4sIIHH")
PLANES = (("Y", 320, 240, 0xe15f4fec), ("U", 160, 120, 0xea4bc6eb), ("V", 160, 120, 0xce8504f3))
FRAME_BYTES = 115200
RECORDS = 115


def equal(label, got, expected):
    if len(got) != len(expected):
        raise SystemExit(f"{label} length {len(got)}, expected {len(expected)}")
    for i, (a, b) in enumerate(zip(got, expected)):
        if a != b:
            raise SystemExit(f"{label} byte {i} got {a:02x}, expected {b:02x}")


def payload(record, n, host):
    magic, frame_id, offset, size, flags = PCR1.unpack_from(record)
    expected = (b"PCR1", 42, 1008*n, 288 if n == 114 else 1008,
                (0x8000 if host else 0) | int(n == 114))
    if (magic, frame_id, offset, size, flags) != expected:
        raise SystemExit(f"Bad PCR1 header in {'host' if host else 'wire'} record {n}")
    if any(record[16+size:]):
        raise SystemExit(f"Nonzero padding in record {n}")
    return record[16:16+size]


def load(directory):
    writer = gzip.decompress((directory / "writer.i420.gz").read_bytes())
    with gzip.open(directory / "rgmii.hex.gz", "rt") as f:
        wire = bytes.fromhex(f.read())
    with gzip.open(directory / "host.hex.gz", "rt") as f:
        words = f.read().splitlines()
        if any(len(w) != 64 for w in words):
            raise SystemExit("Expected one 256-bit host word per line")
        host = b"".join(bytes.fromhex(word)[::-1] for word in words)
    if (len(writer), len(wire), len(host)) != (FRAME_BYTES, 1050*RECORDS, 1024*RECORDS):
        raise SystemExit("Unexpected writer, RGMII or DMA ring file length")

    return writer, wire, host


def check(directory, save=None):
    writer, wire, host = load(directory)
    recovered = bytearray()
    for n in range(RECORDS):
        eth = wire[1050*n:1050*(n+1)]
        equal(f"Header {n}", eth[:22], ETHERNET)
        equal(f"FCS {n}", eth[-4:], pack("<I", crc32(eth[8:-4])))
        body = payload(eth[22:-4], n, False)
        equal(f"Wire record {n}", body, writer[n*1008:(n+1)*1008])
        slot = host[n*1024:(n+1)*1024]
        recovered.extend(payload(slot, n, True))
    print(f"PCR1_PASS records={RECORDS} wire_bytes={len(wire)} fcs_ok={RECORDS} "
          f"host_bytes={len(host)} last_payload=288 padding=720")

    offset = 0
    for name, width, height, crc in PLANES:
        end = offset + width*height
        before, after = writer[offset:end], recovered[offset:end]
        equal(f"Recovered {name}", after, before)
        if crc32(before) != crc or crc32(after) != crc:
            raise SystemExit(f"{name} CRC does not match the synthetic frame")
        print(f"RECOVERY_PASS plane={name} bytes={len(after)} "
              f"writer_crc32={crc32(before):08x} host_crc32={crc32(after):08x}")
        offset = end
    if save:
        with save.open("xb") as output:
            output.write(recovered)
        equal("Saved host frame", save.read_bytes(), recovered)
    print(f"FRAME_PASS bytes={len(recovered)} sha256={sha256(recovered).hexdigest()}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=Path(__file__).resolve().parent / "evidence")
    parser.add_argument("--save", type=Path, help="write the checked frame to a new file")
    args = parser.parse_args()
    try:
        check(args.directory, args.save)
    except (OSError, ValueError, EOFError) as error:
        raise SystemExit(str(error)) from None
