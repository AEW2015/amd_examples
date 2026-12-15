"""Check seven views in a saved full-luma report without accessing hardware."""
import argparse
import json
import math
from pathlib import Path


VIEWS = (*"ABCD", "local1", "local2", "local3")
SOURCES = ("mosaic", "local1", "local2", "local3")


def counts(report, field, names):
    values = report.get(field)
    if not isinstance(values, dict) or set(values) != set(names):
        raise ValueError(f"{field} needs exactly these names: {', '.join(names)}")
    for name, value in values.items():
        if type(value) is not int or value < 0:
            raise ValueError(f"{field}.{name} must be a nonnegative integer")
    return values


def check(report):
    if not isinstance(report, dict) or report.get("luma_comparison") != "full":
        raise ValueError("expected a full-luma report with luma_comparison set to 'full'")
    seconds = report.get("seconds")
    if type(seconds) not in (int, float) or not math.isfinite(seconds) or seconds <= 0:
        raise ValueError("seconds must be finite and positive")
    frames = counts(report, "complete_frames", SOURCES)
    changes = counts(report, "pixel_changes", VIEWS)
    repeats = counts(report, "pixel_repeats", VIEWS)
    longest = counts(report, "longest_repeat_run", VIEWS)

    rows = []
    for view in VIEWS:
        # All four KU040 views share the same incoming mosaic frame clock.
        source = "mosaic" if view in "ABCD" else view
        total = frames[source]
        if total < 2:
            raise ValueError(f"{source} needs at least two complete frames")
        if changes[view] + repeats[view] != total - 1:
            raise ValueError(f"{view} has {changes[view]} changes + {repeats[view]} repeats, "
                             f"expected {total - 1} comparisons for {total} frames")
        # Each change can start one more run of consecutive repeats.
        if not longest[view] <= repeats[view] <= longest[view] * (changes[view] + 1):
            raise ValueError(f"{view} has an impossible longest run of {longest[view]} "
                             f"for {repeats[view]} repeats and {changes[view]} changes")
        fps = total / seconds
        if not math.isfinite(fps) or fps <= 0:
            raise ValueError(f"{source} frame rate is outside the supported numeric range")
        rows.append((view, source, fps, changes[view], repeats[view], longest[view], longest[view] / fps))
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", nargs="?", type=Path,
                        default=Path(__file__).resolve().with_name("luma.json"),
                        help="Saved full-luma JSON (default: %(default)s)")
    args = parser.parse_args()
    try:
        rows = check(json.loads(args.report.read_text(encoding="utf-8")))
    except (OSError, ValueError, OverflowError) as error:
        parser.error(f"{args.report}: {error}")

    print("View    Source      FPS  Changes  Repeats  Longest  Est. seconds")
    for view, source, fps, changes, repeats, longest, duration in rows:
        print(f"{view:<7} {source:<7} {fps:7.3f} {changes:8} {repeats:8} {longest:8} {duration:13.3f}")
    worst = max(row[-1] for row in rows)
    if worst:
        names = ", ".join(row[0] for row in rows if row[-1] == worst)
        print(f"Worst view by estimated repeat duration: {names} ({worst:.3f} s)")
    else:
        print("No repeated luma in any view.")
    print("LUMA_CHECK_PASS")
    print("Consistent counts do not guarantee fresh images.")


if __name__ == "__main__":
    main()
