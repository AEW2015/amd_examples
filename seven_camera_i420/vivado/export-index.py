"""Write the default five diagrams' explicit top-level IP settings as CSV."""
import argparse
import csv
import json
from pathlib import Path
import re
import sys


# Limit the index to the public digital-input recipes.
DIAGRAMS = {
    "capture": {"packet_tx": 2, "quad_video": 8},
    "host": {"local_video": 5, "pcie_stream": 2, "planar_video": 3},
}


def rows(root):
    for project, diagrams in DIAGRAMS.items():
        source = root / project / f"{project}.srcs" / "sources_1" / "bd"
        for diagram, count in diagrams.items():
            path = source / diagram / f"{diagram}.bd"
            cells = json.loads(path.read_text(encoding="utf-8"))["design"]["components"]
            if len(cells) != count:
                raise ValueError(f"{diagram} needs {count} top-level cells in the default design")
            for name, cell in sorted(cells.items()):
                vlnv = cell["vlnv"]
                if not (re.fullmatch(r"[a-zA-Z]\w*", name)
                        and re.fullmatch(r"xilinx\.com:ip:\w+:\d+\.\d+", vlnv)):
                    raise ValueError(f"Unexpected IP or instance in {diagram}")
                settings = []
                for key, field in sorted(cell.get("parameters", {}).items()):
                    value = str(field["value"])
                    if (not re.fullmatch(r"[a-zA-Z]\w*", key)
                            or re.search(r"(?:^|_)(?:quad|bank|loc|pin|gt_selection)(?:$|_)", key, re.I)
                            or not re.fullmatch(r"[\w.]+(?:_GT/s)?", value)):
                        raise ValueError(f"Use the default digital-input settings for {diagram}")
                    settings.append(f"{key}={value}")
                yield project, diagram, name, vlnv, " ".join(settings)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="project folder containing capture and host")
    args = parser.parse_args()
    try:
        records = list(rows(args.output))
    except (OSError, KeyError, TypeError, ValueError) as error:
        parser.error(str(error))
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["project", "diagram", "instance", "vlnv", "settings"])
    writer.writerows(records)


if __name__ == "__main__":
    main()
