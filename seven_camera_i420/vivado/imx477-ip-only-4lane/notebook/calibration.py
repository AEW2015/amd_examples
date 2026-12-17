"""One-shot metering for the J31 IMX477 four-lane reference-chart demo.

Meter an uncorrected BT.709 RGB decode from the normal scene step. The
centre of the picture should include diffuse white or grey. This estimates
white balance and exposure, not a colorimetric profile. It does not alter
the supplied image. Apply the settings to the sensor and FPGA before a
fresh capture.
"""
import numpy as np

# RAW12 pedestal in the earlier imx477_frame.v subtract_black function.
# The 4-lane design passes it straight through the demosaic into the CSC.
_BLACK = 256
# Q12 matrix and 12-bit offsets from control/video.tcl, including rounding.
_CSC = np.array([[745, 2506, 253], [-411, -1381, 1792], [1792, -1628, -164]])
_OFFSETS = np.array([264, 2056, 2056])
# control/sensor.tcl sets 2334 lines per frame with 22 lines of margin.
_LINES, _ANALOG, _MAX_LINES = 2000, 928, 2312


def _samples(image_rgb):
    img = np.asarray(image_rgb)
    if img.ndim != 3 or img.shape[2] != 3 or img.dtype != np.uint8:
        raise ValueError("Provide an 8-bit H×W×3 RGB image.")
    h, w = img.shape[:2]
    if min(h, w) < 16:
        raise ValueError("Image too small to meter.")
    # Ignore dark corners and the direct lamp near the top of this chart.
    step = max(1, min(h, w) // 320)
    return img[h//6:h-h//6:step, w//6:w-w//6:step].reshape(-1, 3).astype(float)


def _whites(samples):
    # Use the same pixels across all channels. Reject shadows, clipped
    # reflections and the very brightest two percent of the remaining field.
    valid = samples[(samples.min(1) > 32) & (samples.max(1) < 244)]
    if len(valid) < max(32, len(samples) // 50):
        return None
    lo, hi = np.percentile(valid[:, 1], [90, 98])
    whites = valid[(valid[:, 1] >= lo) & (valid[:, 1] <= hi)]
    return whites if len(whites) >= 8 else None


def metrics(image_rgb):
    """Return measurements in full-range RGB codes and percent of pixels."""
    samples = _samples(image_rgb)
    whites = _whites(samples)
    rgb = np.median(whites, axis=0) if whites is not None else None
    peaks = samples.max(1)
    return {
        "neutral_rgb": None if rgb is None else rgb.tolist(),
        "neutral_spread": None if rgb is None else float(np.ptp(rgb)),
        "median_luma": round(float(np.median(samples @ [0.2126, 0.7152, 0.0722])), 2),
        "p99_peak": round(float(np.percentile(peaks, 99)), 2),
        "clipped_pct": round(float(100 * np.mean(np.any(np.asarray(image_rgb) >= 254, axis=2))), 3),
        "center_clipped_pct": round(float(100 * np.mean(peaks >= 254)), 3),
    }


def propose(image_rgb):
    """Return sensor settings and FPGA CSC gains/offsets for the next still.

    The three Q8.8 gains scale the RGB columns of both BT.709 matrices.
    The output offsets remove the input pedestal before gain. They include
    the usual narrow-range offsets and the writer's rounding allowance.
    """
    samples = _samples(image_rgb)
    whites = _whites(samples)
    if whites is None:
        raise ValueError("No usable neutral highlights. Check lighting and capture the normal scene again.")
    signal = whites - _BLACK / 16
    ratios = np.median(signal[:, 1:2] / signal, axis=0)
    # Keep two offset codes for rounding. With RAW12 black at 256, each
    # 16 Q12 coefficient units consume one 12-bit offset code.
    gains = np.clip(ratios, 0.5, 3.0)
    gains *= min(1.0, ((_OFFSETS[0] - 2) * 4096 / _BLACK) / (_CSC[0] @ gains))
    codes = np.clip(np.rint(gains * 256), 128, 768).astype(int)
    # Match Tcl round(), which rounds half-integers away from zero.
    coeff = np.sign(_CSC) * ((abs(_CSC) * codes + 128) // 256)
    shift = coeff.sum(axis=1) * _BLACK / 4096
    offsets = np.clip(_OFFSETS - np.sign(shift) * np.floor(abs(shift) + 0.5), 0, 4095)

    # Keep headroom in both raw sensor samples and the balanced output.
    scene = np.maximum(samples - _BLACK / 16, 0)
    raw_peak = np.percentile(scene.max(1), 99.5)
    balanced_peak = np.percentile((scene * codes / 256).max(1), 99.5)
    scale = min(230 / max(1, raw_peak), 224 / max(1, balanced_peak))
    if np.mean(samples.max(1) >= 254) > 0.01:
        scale = min(scale, 0.80)
    scale = float(np.clip(scale, 0.45, 2.0))
    # Lengthen integration first. If already bright, reduce analog gain.
    # Sensor gain is 1024 / (1024 - code). Stay below driver limit 978.
    lines = min(_MAX_LINES, round(_LINES * max(1.0, scale)))
    analog = round(1024 - (1024 - _ANALOG) * lines / (_LINES * scale))
    settings = dict(zip(("red", "green", "blue"), map(int, codes)))
    settings.update(zip(("y_offset", "u_offset", "v_offset"), map(int, offsets)))
    settings.update(exposure=lines, analog=max(0, min(978, analog)),
                    diagnostics={"target_exposure_ratio": round(scale, 3),
                                 "neutral_samples": len(whites),
                                 "neutral_rgb": np.median(whites, axis=0).tolist()})
    return settings
