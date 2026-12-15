"""Offline arithmetic and packet checks. No hardware libraries or data files."""
from pathlib import Path
import re
import struct


def check_slices():
    code = Path(__file__).with_name("rgb12_to_rgb8.v").read_text()
    spans = re.findall(r"s_data\[(\d+):(\d+)\]", code)
    if len(spans) != 6:
        raise ValueError("Expected six slices")

    def remap(word):
        result = 0
        for high, low in spans:
            if int(high) - int(low) != 7:
                raise ValueError("Expected eight-bit components")
            result = result << 8 | (word >> int(low)) & 255
        return result

    for bit in range(72):
        lane, index = divmod(bit, 12)
        expected = (1 << (8 * lane + index - 4)) if index >= 4 else 0
        if remap(1 << bit) != expected:
            raise ValueError(f"Incorrect bit {bit}")
    print(f"SLICE_PASS one_hot=72 output={remap(0x123456789ABCDEF012):012X}")


def check_packets():
    # One synthetic 320 x 240 image with three visibly different plane values.
    image = bytes([32]) * 76800 + bytes([96]) * 19200 + bytes([160]) * 19200
    ethernet = bytes.fromhex("ff ff ff ff ff ff 02 00 00 00 00 a1 88 b7")
    recovered = bytearray()
    for offset in range(0, len(image), 1008):
        payload = image[offset:offset + 1008]
        final = offset + len(payload) == len(image)
        header = struct.pack("<4sIIHH", b"PCR1", 42, offset, len(payload), int(final))
        packet = ethernet + header + payload.ljust(1008, b"\0")
        # An input transfer carries up to eight bytes, low byte first.
        out = bytearray()
        for start in range(0, len(packet), 8):
            lanes = packet[start:start + 8]
            data = int.from_bytes(lanes, "little")
            keep = (1 << len(lanes)) - 1
            for lane in range(8):
                if (keep >> lane) & 1:
                    out.append((data >> (8 * lane)) & 255)
        if out != packet or start != 129 * 8 or keep != 0x3F:
            raise ValueError("Packet width conversion mismatch")
        _, _, position, size, end = struct.unpack_from("<4sIIHH", out, 14)
        if position != len(recovered) or end != (position == 114 * 1008) or any(out[30+size:]):
            raise ValueError("Invalid record boundary or nonzero padding")
        recovered.extend(out[30:30+size])
    if recovered != image or size != 288:
        raise ValueError("Failed to recover the example image")
    print("PACKET_PASS records=115 bytes=115200 beats_per_packet=130 last_keep=0x3F tail=288")


if __name__ == "__main__":
    check_slices()
    check_packets()
