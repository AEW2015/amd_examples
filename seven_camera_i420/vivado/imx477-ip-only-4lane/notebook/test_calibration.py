"""Offline checks for the one-shot exposure and hardware CSC proposal."""
import base64
import json
from pathlib import Path
import unittest

import cv2
import nbformat
import numpy as np

from calibration import metrics, propose


def sensor_and_csc(rgb, plan):
    """Approximate the linear sensor and quantized CSC for static RGB patches."""
    gain = (plan["exposure"] / 2000) * 96 / (1024 - plan["analog"])
    sensor = np.clip(np.rint((rgb.astype(float)*16 - 256)*gain + 256), 0, 4095)
    base = np.array([[745, 2506, 253], [-411, -1381, 1792], [1792, -1628, -164]])
    codes = [plan[c] for c in ("red", "green", "blue")]
    scaled = base * codes / 256
    matrix = np.sign(scaled) * np.floor(abs(scaled) + 0.5)
    offsets = [plan[c] for c in ("y_offset", "u_offset", "v_offset")]
    out = np.floor((sensor @ matrix.T + 2048) / 4096) + offsets
    yuv = np.clip(out, 256, 3840) // 16
    y, u, v = ((yuv - [16, 128, 128]) * [255/219, 255/224, 255/224]).T
    rgb = np.array([y+1.5748*v, y-0.187324*u-0.468124*v, y+1.8556*u]).T
    return np.clip(np.rint(rgb), 0, 255).astype(np.uint8)


class CalibrationTests(unittest.TestCase):
    def test_bounds_and_pedestal(self):
        for rgb in [(118, 184, 87), (200, 200, 200), (40, 240, 41),
                    (241, 40, 241), (241, 235, 46), (33, 33, 33)]:
            with self.subTest(rgb=rgb):
                plan = propose(np.full((60, 60, 3), rgb, np.uint8))
                json.dumps(plan)
                for k, lo, hi in (("exposure", 4, 2312), ("analog", 0, 978),
                                  ("red", 128, 768), ("green", 128, 768),
                                  ("blue", 128, 768), ("y_offset", 0, 4095),
                                  ("u_offset", 0, 4095), ("v_offset", 0, 4095)):
                    self.assertIs(type(plan[k]), int)
                    self.assertTrue(lo <= plan[k] <= hi)
                black = np.full((1, 3), 16, np.uint8)
                self.assertLessEqual(sensor_and_csc(black, plan).max(), 1)

    def test_reject_bad_input(self):
        for src in (np.zeros((80, 80)), np.zeros((80, 80, 3)), np.ones((5, 5, 3), np.uint8),
                    np.zeros((80, 80, 3), np.uint8), np.full((80, 80, 3), 255, np.uint8)):
            with self.assertRaises(ValueError):
                propose(src)

    def test_dynamic_light_and_clipping(self):
        src = np.full((100, 100, 3), 150, np.uint8)
        base = propose(src)
        self.assertGreater(base["exposure"], 2000)
        self.assertEqual(base["red"], base["green"])
        self.assertEqual(base["blue"], base["green"])
        # Top edge glare should not change the estimate.
        src[:12] = 255
        self.assertEqual(propose(src), base)
        self.assertEqual(metrics(src)["clipped_pct"], 12)
        self.assertEqual(metrics(src)["center_clipped_pct"], 0)
        # Broad central clipping should reduce analog gain.
        src[40:60] = 255
        self.assertLess(propose(src)["analog"], 928)

    def test_reference_chart(self):
        # Use the checked-in previews so no external frames or live camera are needed.
        book = Path(__file__).resolve().parents[1] / "IMX477-J31-four-lane.ipynb"
        doc = nbformat.read(book, 4)
        nbformat.validate(doc)
        cells = [c for c in doc.cells if c.cell_type == "code"]
        self.assertEqual(len(cells), 6)
        images = []
        for cell in cells:
            compile(cell.source, book.name, "exec")
            for output in cell.outputs:
                jpeg = output.get("data", {}).get("image/jpeg")
                if jpeg:
                    data = np.frombuffer(base64.b64decode(jpeg), np.uint8)
                    images.append(cv2.imdecode(data, cv2.IMREAD_COLOR)[:, :, ::-1])
        _, normal, calibrated = images
        before = metrics(normal)
        self.assertGreater(before["neutral_spread"], 70)
        self.assertLess(metrics(calibrated)["neutral_spread"], 8)
        expected = metrics(sensor_and_csc(normal[::4, ::4], propose(normal)))
        self.assertLess(expected["neutral_spread"], 8)
        self.assertGreater(expected["median_luma"], before["median_luma"])
        self.assertLess(expected["center_clipped_pct"], 0.2)


if __name__ == "__main__":
    unittest.main()
