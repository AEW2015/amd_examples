#!/usr/bin/env python3
"""Exercise both boards' Ethernet RTL with records from the KU040 mosaic test."""
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import zlib

HERE = Path(__file__).resolve().parent
KU = HERE.parent / "ku040"
SCU = HERE.parent / "scu200"
BASE = os.getenv("IVERILOG_BASE") or os.getenv("ICARUS_LIB")


def run(top, *sources):
    compiler = ["iverilog", "-g2012", "-s", top, "-o", top]
    runtime = ["vvp"]
    if BASE:
        compiler.append("-B" + BASE)
        runtime.append("-M" + BASE)
    subprocess.run([*compiler, *sources], cwd=work, check=True)
    subprocess.run([*runtime, top], cwd=work, check=True, timeout=180)


with TemporaryDirectory(prefix="camera-link-") as work:
    run("mosaic_tb", KU/"tests/mosaic_tb.sv", KU/"rtl/mosaic_i420.sv", KU/"rtl/pcr1_records.sv")
    subprocess.run([sys.executable, KU/"tests/verify_mosaic.py"], cwd=work, check=True)

    # Header, active Y, sacrificial record for FCS corruption, U, V and padded tail.
    source = (Path(work) / "records.bin").read_bytes()
    records = [source[n*1024:(n+1)*1024] for n in (0, 57, 58, 2086, 2604, 3108)]
    (Path(work) / "selected.bin").write_bytes(b"".join(records))

    # Reuse the KU040 test's ODDRE1 model for both data and forwarded clock.
    run("interop_tb", HERE/"interop_tb.sv", KU/"tests/ethernet_tb.sv",
        KU/"rtl/ethernet_record_tx.sv", SCU/"rtl/network/scu200_ethernet_rx.sv")
    wire = (Path(work) / "rgmii.bin").read_bytes()
    expected = bytearray()
    for record in records:
        body = bytes.fromhex("ffffffffffff 0200000000a1 88b7") + record
        expected.extend(b"\x55"*7 + b"\xd5" + body + zlib.crc32(body).to_bytes(4, "little"))
    if wire != expected:
        raise SystemExit("RGMII preamble, addresses, EtherType, payload or FCS mismatch")
    print("INTEROP_PASS 6 KU040 frames, 5 SCU200 commits, 1 rejected FCS, 6,144 PCR1 bytes checked")
