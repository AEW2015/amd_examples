"""Refresh the offline viewer or verify its embedded captures with --check."""
import argparse
from base64 import b64decode, b64encode
import gzip
from pathlib import Path
import re

from check import check, load


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--check", action="store_true", help="do not modify the viewer")
    args = cli.parse_args()
    root = Path(__file__).resolve().parent
    directory = root / "evidence"
    check(directory)
    data = b"".join(load(directory))
    html = root / "packet-viewer.html"
    text = html.read_text(encoding="utf-8")
    matches = list(re.finditer(r'const packed="([A-Za-z0-9+/=]*)";', text))
    if len(matches) != 1:
        raise SystemExit("Expected a single embedded capture")
    match = matches[0]
    if args.check:
        if gzip.decompress(b64decode(match[1], validate=True)) != data:
            raise SystemExit("Embedded capture differs from evidence")
    else:
        encoded = b64encode(gzip.compress(data, mtime=0)).decode("ascii")
        text = text[:match.start(1)] + encoded + text[match.end(1):]
        html.write_text(text, encoding="utf-8")
    print("VIEWER_PASS")


if __name__ == "__main__":
    main()
