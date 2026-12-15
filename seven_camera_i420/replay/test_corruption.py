"""Prove the offline checker rejects one-bit changes in temporary copies."""
import gzip
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
EVIDENCE = HERE / "evidence"


def reject(target, offset, message, bit=0):
    with tempfile.TemporaryDirectory() as work:
        trial = Path(work) / "trial"
        shutil.copytree(EVIDENCE, trial)
        path = trial / target
        with gzip.open(path, "rt") as f:
            lines = f.read().splitlines()
        # Captures print one byte per RGMII line and one 256-bit word per host line.
        width = 32 if target == "host.hex.gz" else 1
        line, lane = divmod(offset, width)
        word = int(lines[line], 16) ^ (1 << (8*lane + bit))
        lines[line] = f"{word:0{width*2}x}"
        with gzip.open(path, "wt") as f:
            f.write("\n".join(lines) + "\n")
        result = subprocess.run([sys.executable, str(HERE / "check.py"), str(trial)],
                                text=True, capture_output=True)
        if result.returncode != 1 or not result.stderr.startswith(message):
            raise SystemExit(f"Expected {message!r}, got {result.stderr!r}")
        print("REJECT_PASS", result.stderr.strip())


if __name__ == "__main__":
    reject("rgmii.hex.gz", 1046, "FCS 0 byte 0")
    reject("host.hex.gz", 15, "Bad PCR1 header in host record 0", bit=7)
    reject("host.hex.gz", 115*1024-1, "Nonzero padding in record 114")
    for plane, start in (("Y", 0), ("U", 76800), ("V", 96000)):
        slot, lane = divmod(start, 1008)
        reject("host.hex.gz", slot*1024+16+lane, f"Recovered {plane} byte 0")
