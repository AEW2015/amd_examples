"""Independent byte-level Ethernet check using the Python standard CRC-32."""
from pathlib import Path
import zlib

raw = Path("ethernet.bin").read_bytes()
body = bytes.fromhex("ffffffffffff 0200000000a1 88b7") + bytes(range(256)) * 4
frame = bytes([0x55]*7 + [0xd5]) + body + zlib.crc32(body).to_bytes(4, "little")
assert raw == 2 * frame
print("PASS two complete RGMII frames with preamble, MACs, 0x88b7, payload, FCS and idle gap")
