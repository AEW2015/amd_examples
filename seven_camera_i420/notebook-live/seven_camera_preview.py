"""PCIe I420 record decoder for the seven-camera notebook."""

from collections import deque
from dataclasses import dataclass
import errno
from functools import lru_cache
import os
import struct
import threading
import time


RECORD_BYTES = 1024
HEADER = struct.Struct("<4sIIHH")
END, MOSAIC = 1, 0x8000
CAMERA_SHIFT, CAMERA_MASK = 8, 0x0300
WIDTH, CODED_HEIGHT, VISIBLE_HEIGHT = 1920, 1088, 1080
FRAME_BYTES = WIDTH * CODED_HEIGHT * 3 // 2
TILES = ((160, 30, 640, 480), (1120, 30, 640, 480),
         (160, 570, 640, 480), (1120, 570, 640, 480))
SOURCES = ("mosaic", "local1", "local2", "local3")

NAMES = ("a", "b", "c", "d", "local1", "local2", "local3")
LABELS = ("Tile A", "Tile B", "Tile C", "Tile D", "Local 1", "Local 2", "Local 3")


@lru_cache(maxsize=1)
def _limited_bt709_to_bgr():
    import numpy as np

    luma = 255 / 219
    chroma = 255 / 224
    coefficients = np.array([[luma, 1.8556 * chroma, 0],
                             [luma, -0.187324 * chroma, -0.468124 * chroma],
                             [luma, 0, 1.5748 * chroma]], dtype=np.float32)
    offsets = -(coefficients @ np.array([16, 128, 128], dtype=np.float32))
    return np.column_stack((coefficients, offsets))


@dataclass(frozen=True)
class Frame:
    frame_id: int
    captured_at: float
    data: bytes


class RawFrame:
    """Validate offsets independently for each interleaved camera stream."""

    def __init__(self):
        self.frame_id = None
        self.offset = 0
        self.data = bytearray(FRAME_BYTES)
        self.incomplete = 0

    def push(self, frame_id, offset, length, end_of_frame, payload):
        if offset == 0:
            self.incomplete += int(self.frame_id is not None)
            self.frame_id, self.offset = frame_id, 0
        if self.frame_id != frame_id:
            return None
        end = offset + length
        if (offset != self.offset or not 0 < length <= RECORD_BYTES - HEADER.size
                or end > FRAME_BYTES or end_of_frame != (end == FRAME_BYTES)):
            self.incomplete += 1
            self.frame_id = None
            return None
        self.data[offset:end] = payload[:length]
        self.offset = end
        if end_of_frame:
            self.frame_id = None
            return Frame(frame_id, time.monotonic(), bytes(self.data))
        return None


class RecordReader:
    """Select the mosaic or one local source for each PCR1 I420 record."""

    def __init__(self):
        self.assemblers = {name: RawFrame() for name in SOURCES}

    def push(self, records):
        if len(records) % RECORD_BYTES:
            raise ValueError("PCIe driver returned a partial record")
        block = memoryview(records)
        for start in range(0, len(block), RECORD_BYTES):
            magic, frame_id, offset, length, flags = HEADER.unpack_from(block, start)
            if magic != b"PCR1":
                raise ValueError("Invalid PCIe PCR1 record")
            # Accept only I420 flags. Ignore all other traffic on the shared ring.
            if flags & ~(END | MOSAIC | CAMERA_MASK):
                continue
            camera = (flags & CAMERA_MASK) >> CAMERA_SHIFT
            if bool(flags & MOSAIC) == bool(camera):
                continue
            name = SOURCES[camera]
            payload = block[start + HEADER.size:start + RECORD_BYTES]
            frame = self.assemblers[name].push(frame_id, offset, length, bool(flags & END), payload)
            if frame is not None:
                yield name, frame


class Viewer:
    """One nonblocking PCIe DMA reader with bounded preview queues."""

    def __init__(self, device, buffer_frames=0):
        if buffer_frames < 0:
            raise ValueError("Preview buffer size must be nonnegative")
        self.device = device
        self.stop = threading.Event()
        self.lock = threading.Lock()
        self.frames = {}
        self.buffer_frames = buffer_frames
        self.pending = {name: deque(maxlen=buffer_frames + 1) for name in SOURCES}
        self.presented = {}
        self.error = None
        self.incomplete = {}
        self.thread = threading.Thread(target=self._run, name="seven-camera-pcie")

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *exception):
        self.stop.set()
        self.thread.join()

    def snapshot(self):
        with self.lock:
            return dict(self.frames), self.error, dict(self.incomplete)

    def playout(self):
        """Advance each stream by one frame on the display clock."""
        if not self.buffer_frames:
            return self.snapshot()
        with self.lock:
            for name, pending in self.pending.items():
                if pending and (name in self.presented or len(pending) >= self.buffer_frames):
                    self.presented[name] = pending.popleft()
            return dict(self.presented), self.error, dict(self.incomplete)

    def _run(self):
        reader = RecordReader()
        try:
            fd = os.open(self.device, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
            try:
                while not self.stop.is_set():
                    try:
                        records = os.read(fd, 384 * RECORD_BYTES)
                    except BlockingIOError as exc:
                        if exc.errno != errno.EAGAIN:
                            raise
                        self.stop.wait(0.001)
                        continue
                    if not records:
                        raise EOFError("I420 input stream ended")
                    for name, frame in reader.push(records):
                        with self.lock:
                            self.frames[name] = frame
                            if self.buffer_frames:
                                self.pending[name].append(frame)
                            self.incomplete = {key: a.incomplete for key, a in reader.assemblers.items()}
            finally:
                os.close(fd)
        except Exception as exc:
            with self.lock:
                self.error = f"{type(exc).__name__}: {exc}"


def jpeg_preview(frame, crop=None, max_width=384, rotate_180=False):
    """Crop planar I420 and render a limited-range BT.709 image for the notebook."""
    import cv2
    import numpy as np

    x, y, width, height = crop or (0, 0, WIDTH, VISIBLE_HEIGHT)
    if any(value % 2 for value in (x, y, width, height)) or width <= 0 or height <= 0:
        raise ValueError("I420 preview requires an even, positive crop")
    if x < 0 or y < 0 or x + width > WIDTH or y + height > VISIBLE_HEIGHT or max_width < 1:
        raise ValueError("Preview crop or display width is out of range")
    luma_bytes = WIDTH * CODED_HEIGHT
    quarter = luma_bytes // 4
    data = np.frombuffer(frame.data, dtype=np.uint8)
    luma = data[:luma_bytes].reshape(CODED_HEIGHT, WIDTH)
    cb = data[luma_bytes:luma_bytes + quarter].reshape(CODED_HEIGHT // 2, WIDTH // 2)
    cr = data[luma_bytes + quarter:].reshape(CODED_HEIGHT // 2, WIDTH // 2)
    out_width = min(max_width, width)
    out_height = max(1, round(height * out_width / width))
    plane_size = (out_width, out_height)
    y_plane = cv2.resize(luma[y:y + height, x:x + width], plane_size, interpolation=cv2.INTER_AREA)
    chroma = (slice(y // 2, (y + height) // 2), slice(x // 2, (x + width) // 2))
    u_plane, v_plane = [cv2.resize(channel[chroma], plane_size, interpolation=cv2.INTER_LINEAR)
                        for channel in (cb, cr)]
    yuv = cv2.merge((y_plane, u_plane, v_plane))
    bgr = cv2.transform(yuv, _limited_bt709_to_bgr())
    if rotate_180:
        bgr = cv2.rotate(bgr, cv2.ROTATE_180)
    # The notebook transports smaller thumbnails to the browser. Camera data stays I420.
    ok, thumbnail = cv2.imencode(".jpg", bgr, [cv2.IMWRITE_JPEG_QUALITY, 85])
    if not ok:
        raise RuntimeError("Could not prepare the browser thumbnail")
    return thumbnail.tobytes()


def thumbnails(frames, width=384, rotate_last=False):
    """Return seven JPEG display images keyed by view name, omitting missing inputs."""
    result = {}
    for i, name in enumerate(NAMES):
        frame = frames.get("mosaic" if i < 4 else name)
        if frame is not None:
            result[name] = jpeg_preview(frame, TILES[i] if i < 4 else None, width,
                                        rotate_180=rotate_last and i == 6)
    return result


def _test_card(index, width, height):
    """A deterministic color target with radial detail and a grayscale ramp."""
    import cv2
    import numpy as np

    # Lay out the pattern on a 640-pixel grid, then sample at the input resolution.
    h = 640 * height // width
    palette = [(53, 201, 248), (66, 208, 157), (255, 134, 89), (175, 127, 255),
               (249, 104, 151), (64, 216, 222), (173, 217, 82)]
    accent = palette[index]
    card = np.full((h, 640, 3), (18, 27, 42), np.uint8)
    ink = (241, 245, 248)
    for x in range(0, 640, 32):
        card[:, x] = (38, 54, 73)
    for y in range(0, h, 32):
        card[y] = (38, 54, 73)
    card[24:31, 28:612] = accent
    card[52:h-112, 28:252] = accent
    label = ("A", "B", "C", "D", "01", "02", "03")[index]
    font = cv2.FONT_HERSHEY_SIMPLEX
    scale = 4.6 if index < 4 else 3.6
    size = cv2.getTextSize(label, font, scale, 10)[0]
    cv2.putText(card, label, (140-size[0]//2, (h-60+size[1])//2),
                font, scale, (18, 27, 42), 10, cv2.LINE_AA)

    center = (435, (h-60)//2)
    radius = (h-178)//2
    for step in range(32):
        start = step * 11.25
        cv2.ellipse(card, center, (radius, radius), 0, start, start+5.625,
                    ink, -1, cv2.LINE_AA)
    cv2.circle(card, center, radius+9, accent, 3, cv2.LINE_AA)
    cv2.circle(card, center, 14, accent, -1, cv2.LINE_AA)
    for j in range(8):
        card[h-92:h-50, 28+36*j:64+36*j] = round(255*j/7)
    for j, color in enumerate(palette):
        card[h-92:h-50, 318+42*j:360+42*j] = color
    cv2.putText(card, f"I420   /   {width} x {height}", (28, h-17), font, .71, ink, 1, cv2.LINE_AA)
    cv2.putText(card, "BT.709", (535, h-17), font, .71, ink, 1, cv2.LINE_AA)
    return cv2.resize(card, (width, height), interpolation=cv2.INTER_LINEAR)


def synthetic_frames():
    """Produce one padded I420 mosaic and three padded local frames without any I/O."""
    import cv2
    import numpy as np

    # RGB to limited-range BT.709, then average each 2x2 chroma block.
    matrix = np.array([[.182586, .614231, .062007, 16],
                       [-.100644, -.338572, .439216, 128],
                       [.439216, -.398942, -.040274, 128]], dtype=np.float32)
    frames = {}
    for source_id, source in enumerate(SOURCES):
        y = np.full((CODED_HEIGHT, WIDTH), 16, np.uint8)
        u = np.full((CODED_HEIGHT//2, WIDTH//2), 128, np.uint8)
        v = u.copy()
        rects = TILES if source_id == 0 else [(0, 0, WIDTH, VISIBLE_HEIGHT)]
        for tile, (x, top, w, h) in enumerate(rects):
            card = _test_card(tile if source_id == 0 else 3+source_id, w, h)
            channels = cv2.split(cv2.transform(card, matrix))
            y[top:top+h, x:x+w] = channels[0]
            for plane, values in zip((u, v), channels[1:]):
                plane[top//2:(top+h)//2, x//2:(x+w)//2] = cv2.resize(
                    values, (w//2, h//2), interpolation=cv2.INTER_AREA)
        frames[source] = Frame(source_id+1, 0.0, y.tobytes()+u.tobytes()+v.tobytes())
    return frames
