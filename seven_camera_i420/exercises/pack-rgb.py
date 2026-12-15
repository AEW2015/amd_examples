"""Practice two-pixel RGB packing using the exercise's MSB truncation rule."""
import argparse
import re


def word(text, digits):
    if not re.fullmatch(rf"(?:0[xX])?[0-9a-fA-F]{{{digits}}}", text):
        raise ValueError(f"Use {digits} hex digits including leading zeros, optionally prefixed with 0x")
    return int(text, 16)


def convert(data):
    # Component order from the least significant end, for both pixels.
    result = 0
    for lane, label in enumerate(("G0", "B0", "R0", "G1", "B1", "R1")):
        start = 12 * lane
        component = (data >> start) & 0xfff
        reduced = component >> 4
        result |= reduced << (8 * lane)
        print(f"{label} [{start+11:2}:{start:2}] {component:03X} -> "
              f"[{8*lane+7:2}:{8*lane:2}] {reduced:02X}")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input72")
    parser.add_argument("prediction48", nargs="?")
    args = parser.parse_args()
    try:
        data = word(args.input72, 18)
        prediction = word(args.prediction48, 12) if args.prediction48 else None
    except ValueError as exc:
        parser.error(str(exc))
    result = convert(data)
    print(f"VIDEO_IN 0x{result:012X}")
    if prediction is not None:
        if prediction != result:
            parser.exit(1, f"Your word 0x{prediction:012X} differs. Check the six lane values.\n")
        print("PACK_PASS")
