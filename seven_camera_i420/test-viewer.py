"""Run the seven-camera notebook offline with synthetic I420 data and a fake display."""
import argparse
import base64
from contextlib import nullcontext
from html.parser import HTMLParser
import os
from pathlib import Path
import struct
import sys
from unittest.mock import Mock, patch

import cv2
import IPython.display
import nbformat
import numpy as np

HERE = Path(__file__).resolve().parent / "notebook-live"
SOURCES = ("mosaic", "local1", "local2", "local3")
LABELS = ("Tile A", "Tile B", "Tile C", "Tile D", "Local 1", "Local 2", "Local 3")
LEVELS = (32, 60, 88, 116, 144, 172, 200)


def pictures():
    """Give each camera a different luma and mark the bottom of the PMOD picture."""
    y = np.full((1088, 1920), 16, dtype=np.uint8)
    uv = bytes([128]) * (1920 * 544)
    for level, (x, top) in zip(LEVELS, ((160, 30), (1120, 30), (160, 570), (1120, 570))):
        y[top:top+480, x:x+640] = level
    yield y.tobytes() + uv
    for level in LEVELS[4:]:
        y[:1080] = level
        if level == LEVELS[-1]:
            y[540:1080] = 220
        yield y.tobytes() + uv


def record(frame_id, offset, data, flags):
    return struct.pack("<4sIIHH", b"PCR1", frame_id, offset, len(data), flags) + data.ljust(1008, b"\0")


def test_reader(reader):
    inputs = tuple(pictures())
    frames = {}
    for offset in range(0, 3133440, 1008):
        batch = bytearray()
        for i, tag in enumerate((0x8000, 0x100, 0x200, 0x300)):
            data = inputs[i][offset:offset+1008]
            last = offset + len(data) == len(inputs[i])
            batch += record(101+i, offset, data, tag | last)
        if offset == 1008:
            # None of these records should restart a valid stream.
            for tag in (0, 0x8100, 0x8200, 0x8300, 0x8002, 0x8004,
                        0x8008, 0x8080, 0x400, 0x102, 0x104, 0x110):
                batch += record(99, 0, b"unrelated", tag)
        for name, frame in reader.push(batch):
            assert name not in frames, name
            frames[name] = frame
    assert set(frames) == set(SOURCES)
    for i, name in enumerate(SOURCES):
        assert frames[name].frame_id == 101+i and frames[name].data == inputs[i], name
        assert reader.assemblers[name].incomplete == 0
    for invalid in (b"partial", bytes(1024)):
        try:
            list(reader.push(invalid))
        except ValueError:
            continue
        raise AssertionError("Accepted invalid record")
    assert not list(reader.push(record(1, 0, b"abc", 0x100) + record(1, 4, b"d", 0x100)))
    assert not list(reader.push(record(2, 0, b"abc", 0x101)))
    assert reader.assemblers["local1"].incomplete == 2
    print("I420_PASS streams=4 bytes=12533760 ignored=12 malformed=4")
    return frames


class Cards(HTMLParser):
    def __init__(self):
        super().__init__()
        self.images = []

    def handle_starttag(self, tag, attrs):
        if tag == "img":
            props = dict(attrs)
            mime, data = props["src"].split(",", 1)
            assert mime == "data:image/jpeg;base64", mime
            raw = base64.b64decode(data, validate=True)
            assert raw.startswith(b"\xff\xd8") and raw.endswith(b"\xff\xd9")
            pixels = cv2.imdecode(np.frombuffer(raw, dtype=np.uint8), cv2.IMREAD_COLOR)
            assert pixels is not None
            self.images.append((props["alt"], pixels))


def parse_cards(page):
    cards = Cards()
    cards.feed(page)
    assert tuple(label for label, _ in cards.images) == LABELS
    for i, (label, image) in enumerate(cards.images):
        assert image.shape == (288 if i < 4 else 216, 384, 3), label
    return [pixels for label, pixels in cards.images]


def test_demo(settings, code, export):
    assert settings["LIVE_DEVICE"] is None
    env = dict(settings, Viewer=Mock(side_effect=AssertionError("Unexpected viewer")))
    with patch.object(IPython.display, "display") as display, \
            patch.object(os, "open", side_effect=AssertionError("Unexpected device access")) as opened:
        exec(code, env)
        opened.assert_not_called()
    env["Viewer"].assert_not_called()
    assert display.call_count == 1
    page = display.call_args.args[0].data
    assert "Offline" in page
    images = parse_cards(page)
    generated = settings["thumbnails"](settings["synthetic_frames"]())
    assert len(set(generated.values())) == 7
    for name, pixels in zip(settings["NAMES"], images):
        jpeg = generated[name]
        expected = cv2.imdecode(np.frombuffer(jpeg, np.uint8), cv2.IMREAD_COLOR)
        assert np.array_equal(expected, pixels), name
        if export:
            (HERE / "preview").mkdir(exist_ok=True)
            (HERE / "preview" / (name + ".jpg")).write_bytes(jpeg)
    print("OFFLINE_PASS deterministic=7 tiles=4 local=3")


def test_live(settings, code, frames):
    viewer = Mock()
    viewer.playout.side_effect = [(frames, None, {}), KeyboardInterrupt()]
    viewer.snapshot.return_value = (frames, None, {})
    env = dict(settings, Viewer=lambda *a, **kw: nullcontext(viewer),
               LIVE_DEVICE="fixture", ROTATE_LAST=True, RUN_SECONDS=2)
    with patch.object(IPython.display, "display") as display, \
            patch.object(os, "open", side_effect=AssertionError("Unexpected device access")) as opened:
        exec(code, env)
        opened.assert_not_called()
    assert display.call_args.args[0].data.count("Waiting for I420") == 7
    updates = display.return_value.update.call_args_list
    assert len(updates) == 2 and "Viewer stopped" in updates[-1].args[0].data
    images = parse_cards(updates[0].args[0].data)
    for i, image in enumerate(images):
        # Verify crop assignments and the optional half-turn on local input 3.
        for row, level in ((24, 220 if i == 6 else LEVELS[i]), (-24, LEVELS[i])):
            expected = (level - 16) * 255 / 219
            assert abs(image[row].mean() - expected) < 4, LABELS[i]
    print("MOCK_LIVE_PASS jpeg=7 rotation=local3")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without Python optimization so all checks execute.")
    sys.dont_write_bytecode = True
    os.chdir(HERE)
    path = HERE / "seven-camera-live-i420.ipynb"
    notebook = nbformat.read(path, as_version=4)
    nbformat.validate(notebook)
    setup, run = [compile(c.source, str(path), "exec") for c in notebook.cells if c.cell_type == "code"]
    settings = {}
    print("Offline test using synthetic frames and an in-memory viewer")
    with patch("builtins.print"), patch.object(os, "open", side_effect=AssertionError("Unexpected file access")):
        exec(setup, settings)
    import seven_camera_preview as helper

    assert Path(helper.__file__).resolve().parent == HERE
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--export", action="store_true", help="Refresh the seven classroom JPEGs")
    args = parser.parse_args()
    test_demo(settings, run, args.export)
    frames = test_reader(helper.RecordReader())
    test_live(settings, run, frames)
