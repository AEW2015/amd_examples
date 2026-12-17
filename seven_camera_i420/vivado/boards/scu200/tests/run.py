#!/usr/bin/env python3
"""Simulate the SCU200 writer pool and PCIe transport with Icarus Verilog."""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zlib

TESTS = Path(__file__).resolve().parent
RTL = TESTS.parent / "rtl"
WRITERS = [
    RTL / (name + ".sv")
    for name in ("camera_frame_pool", "frame_scheduler", "camera_i420_writer",
                 "i420_write_gather", "yuyv_to_i420")
]


def record(frame, offset, chunk, last, camera):
    header = struct.pack("<4sIIHBB", b"PCR1", frame, offset, len(chunk), last, camera)
    return header + chunk.ljust(1008, b"\x00")


def vectors(work, frame_size):
    expected = bytearray()
    for camera in (1, 2, 3):
        pixels = bytes((camera + i) % 256 for i in range(256)) * (frame_size // 256)
        for offset in range(0, frame_size, 1008):
            chunk = pixels[offset:offset + 1008]
            expected.extend(record(0x12340000 + camera, offset, chunk,
                                   offset + len(chunk) == frame_size, camera))
    remote = record(0xF00DFEED, 0, bytes((i + 31) % 256 for i in range(1008)), True, 0)
    body = bytes(range(12)) + b"\x88\xb7" + remote
    wire = b"\x55" * 7 + b"\xd5" + body + struct.pack("<I", zlib.crc32(body))
    (work / "gmii.hex").write_text("".join(f"{b:02x}\n" for b in wire))
    # The receiver marks records from J17 in the high bit of byte 15.
    return expected, remote[:15] + b"\x80" + remote[16:]


def compare(work, expected, remote):
    actual = bytearray()
    with (work / "dma.hex").open() as dma:
        for line in dma:
            actual.extend(bytes.fromhex(line)[::-1])
    # Arbitration may interleave the Ethernet record between local records.
    positions = [i for i in range(0, len(actual), 1024) if actual[i + 15] & 128]
    if len(positions) != 1 or actual[positions[0]:positions[0]+1024] != remote:
        raise SystemExit("J17 record count, source tag or payload mismatch")
    del actual[positions[0]:positions[0]+1024]
    if len(actual) != len(expected):
        raise SystemExit("Local DMA length mismatch")
    if actual != expected:
        i = next(i for i, byte in enumerate(actual) if byte != expected[i])
        raise SystemExit(f"Local DMA mismatch at byte {i}, got {actual[i]:02x}, wanted {expected[i]:02x}")
    print(f"DMA_MATCH {len(actual)+len(remote):,} bytes including all PCR1 headers and padding")


def simulate(work, top, sources, options=()):
    prefix = os.environ.get("IVERILOG_BASE")
    compiler = ["iverilog", "-g2012", "-s", top, "-o", top]
    runtime = ["vvp"]
    if prefix:
        compiler.append("-B" + prefix)
        runtime.append("-M" + prefix)
    files = [TESTS / "models.sv", *sources, TESTS / (top + ".sv")]
    result = subprocess.run([*compiler, *options, *files], cwd=work,
                            stderr=subprocess.PIPE, text=True)
    # Icarus reports a verbose, harmless sensitivity list expansion for always_comb.
    for line in result.stderr.splitlines():
        if result.returncode or "constant selects in always_*" not in line:
            print(line)
    result.check_returncode()
    subprocess.run([*runtime, top], cwd=work, check=True, timeout=300)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full", action="store_true",
                        help="Send three 1920 × 1088 I420 frames through the transport")
    parser.add_argument("--xpm-cdc", type=Path, help="Path to the vendor xpm_cdc.sv model")
    parser.add_argument("--bmg-dir", type=Path,
                        help="Generated BD directory containing ip/ and ipshared/ for J17")
    args = parser.parse_args()
    if not all(shutil.which(tool) for tool in ("iverilog", "vvp")):
        parser.error("Add iverilog and vvp to PATH")
    size = 3133440 if args.full else 2048
    network = sorted((RTL / "network").glob("*.sv"))
    network.append(RTL / "network" / "scu200_native_network_transport.v")
    options = []
    if args.xpm_cdc:
        # Icarus cannot parse the vendor model's full assertion language.
        options += ["-DVENDOR_CDC", "-DONESPIN", "-DOBSOLETE"]
        network.append(args.xpm_cdc.resolve(strict=True))
    if args.bmg_dir:
        root = args.bmg_dir.resolve(strict=True)
        wrappers = list(root.glob("ip/*/sim/*J17_Packet_Memory*.v"))
        models = list(root.glob("ipshared/*/simulation/blk_mem_gen_v8_4.v"))
        if len(wrappers) != 1 or len(models) != 1:
            parser.error("Expected one J17 BMG wrapper and one simulation model in --bmg-dir")
        options.append(f"-DJ17_MEMORY={wrappers[0].stem}")
        network.extend(models + wrappers)
    network.insert(0, TESTS / "packet_ram_model.sv")
    with tempfile.TemporaryDirectory(prefix="scu200-tests-") as temp:
        work = Path(temp)
        simulate(work, "writers_tb", WRITERS)
        simulate(work, "queue_tb", network, options)
        expected, remote = vectors(work, size)
        options.append(f"-Ptransport_tb.FRAME_BYTES={size}")
        simulate(work, "transport_tb", network, options)
        compare(work, expected, remote)


if __name__ == "__main__":
    main()
