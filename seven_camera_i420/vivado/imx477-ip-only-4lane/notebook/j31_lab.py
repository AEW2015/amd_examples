"""SCU200 J31 notebook support. Importing this module never touches hardware."""
from contextlib import contextmanager
from datetime import datetime
import fcntl
import hashlib
from html import escape
import json
import os
from pathlib import Path
import re
import signal
import shutil
import subprocess as sp
import tempfile
import time

import cv2
import numpy as np

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parent
RUNS = PROJECT / 'notebook-runs'
FPGA = PROJECT / 'build'
VIVADO = os.environ.get('VIVADO', 'vivado')
FFMPEG = os.environ.get('FFMPEG', 'ffmpeg')
SETTINGS = ('exposure', 'analog', 'red', 'green', 'blue', 'y_offset', 'u_offset', 'v_offset')


def progress_data(title, percent, detail, failed=False):
    """A single, updatable Jupyter output, with a plain-text fallback."""
    color = '#c74837' if failed else '#168265' if percent == 100 else '#2684d9'
    return {
        'text/plain': f'{title} · {percent}% · {detail}',
        'text/html': (
            '<div style="display:flex;align-items:center;flex-wrap:wrap;gap:8px;font-size:13px">'
            f'<strong>{escape(title)}</strong>'
            f'<progress aria-label="{escape(title)}" max="100" value="{percent}" '
            f'style="width:155px;height:12px;accent-color:{color}">{percent}%</progress>'
            f'<span style="font-variant-numeric:tabular-nums">{percent}%</span>'
            f'<span>{escape(detail)}</span></div>'
        ),
    }


# These are stage milestones. Only the enclosing notebook cell can finish at 100%.
_MILESTONES = {
    'Programming J31': (55, 'Loading the four-lane image over JTAG'),
    'SCU200 DONE=1': (90, 'Checking the programmed design'),
    'INFO: [Labtools 27-2285]': (16, 'Connecting to the hardware server'),
    'INFO: [Labtoolstcl 44-466]': (23, 'Opening the SCU200 JTAG target'),
    'J31 CSI-2': (28, 'Checking the sensor over I²C'),
    'DDR calibrated=1': (32, 'Checking the camera profile'),
    'SETTINGS ': (37, 'Capturing one frame'),
    'DDR overwritten=6': (42, 'Reading I420 from LPDDR5'),
    'J31 IMX477 ready': (90, 'Checking sensor timing and format'),
    'FRAME ': (91, 'Checking the downloaded frame'),
    'STAGE_OK ': (93, 'Closing the JTAG session'),
}


def _milestone(line):
    counts = re.fullmatch(r'(PROFILE|DDR)_PROGRESS (\d+) (\d+)', line)
    if counts:
        kind, done, total = counts.groups()
        if 0 < int(done) <= int(total):
            if kind == 'PROFILE':
                return 28 + 60 * int(done) // int(total), f'I²C registers · {done}/{total}'
            return 42 + 48 * int(done) // int(total), f'LPDDR5 bursts · {done}/{total}'
    for prefix, milestone in _MILESTONES.items():
        if line.startswith(prefix):
            return milestone
    return 0, ''


def _command(argv, directory, output, seconds, lock, advance):
    """Save Vivado's full log while showing actionable progress in the cell."""
    path = directory / output
    with path.open('w') as log, path.open(errors='replace') as reader:
        proc = sp.Popen(argv, cwd=directory, stdout=log, stderr=sp.STDOUT,
                        start_new_session=True, stdin=sp.DEVNULL, pass_fds=(lock.fileno(),))
        try:
            deadline = time.monotonic() + seconds
            pending = ''
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise sp.TimeoutExpired(argv, seconds)
                try:
                    result = proc.wait(timeout=min(.2, remaining))
                except sp.TimeoutExpired:
                    result = None
                *lines, pending = (pending + reader.read()).split('\n')
                for line in lines:
                    advance(*_milestone(line))
                if result is not None:
                    break
        except BaseException:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)
                try:
                    proc.wait(timeout=10)
                except sp.TimeoutExpired:
                    os.killpg(proc.pid, signal.SIGKILL)
                    proc.wait()
            print(f'Interrupted. Check {path} before restarting from step 1.')
            raise
    text = path.read_text(errors='replace')
    if result:
        details = '\n'.join(text.splitlines()[-20:])
        raise RuntimeError(f'{path}\n{details}')
    return text


def _verify_image():
    """Reject missing or mixed output pairs before opening Hardware Manager."""
    manifest = FPGA / 'image.sha256'
    if not manifest.is_file():
        raise RuntimeError('Missing build/image.sha256. Run implement.tcl first.')
    entries = manifest.read_text().splitlines()
    for index, name in enumerate(('j31.pdi', 'j31.ltx')):
        path = FPGA / name
        if not path.is_file() or not path.stat().st_size:
            raise RuntimeError(f'Missing {path}. Run implement.tcl first.')
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        if len(entries) != 2 or entries[index].split() != [digest, name]:
            raise RuntimeError(f'Image checksum mismatch for {name}. Rebuild the PDI and LTX together.')
    ltx = json.loads((FPGA / 'j31.ltx').read_text())
    cores = ltx['ltx_root']['ltx_data'][0]['debug_cores']
    if not {'jtag_axi', 'lpddrmc'} <= {core.get('ipName') for core in cores}:
        raise RuntimeError('Expected the J31 image with JTAG AXI and LPDDR5 probes.')


def _check_idle():
    driver = Path('/sys/bus/pci/drivers/scu200_network')
    if Path('/dev/scu200-network').exists() or any(driver.glob('????:??:??.?')):
        raise RuntimeError('The seven-camera PCIe device is active. Use an idle, detached SCU200.')


@contextmanager
def _access():
    with (RUNS / '.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError('Another notebook step is using J31. Wait for it to finish.') from None
        _check_idle()
        yield lock


def _fresh_dir(parent, name):
    parent.mkdir(exist_ok=True, parents=True)
    return Path(tempfile.mkdtemp(prefix=datetime.now().strftime('%Y%m%d-%H%M%S-')+name+'-', dir=parent))


class Session:
    def __init__(self, cable='auto'):
        self.cable = cable
        self.path = _fresh_dir(RUNS, 'j31')
        self.phase = 0
        self._bar = None

    @contextmanager
    def progress(self, title):
        """Keep the bar open through validation, preview and any final measurements."""
        from IPython.display import display
        self._title, self._percent = title, 0
        self._bar = display(progress_data(title, 0, 'Starting'), raw=True, display_id=True)
        try:
            yield
        except BaseException as exc:
            if self._bar is not None:
                state = 'Interrupted' if isinstance(exc, KeyboardInterrupt) else 'Failed'
                self._bar.update(progress_data(title, self._percent, state, failed=True), raw=True)
            raise
        else:
            self._advance(100, 'Complete')
        finally:
            self._bar = None

    def _advance(self, percent, detail):
        if self._bar is not None and percent > self._percent:
            self._percent = percent
            self._bar.update(progress_data(self._title, percent, detail), raw=True)

    def program(self):
        self.phase = 0
        if not shutil.which(FFMPEG) or not shutil.which(VIVADO):
            raise RuntimeError('Start Jupyter with vivado and ffmpeg on PATH or set VIVADO and FFMPEG.')
        if not re.fullmatch(r'[a-zA-Z0-9_][a-zA-Z0-9_.-]*', self.cable):
            raise ValueError('Use auto or the last component of the Hardware Manager target name.')
        print(f'Run folder  {self.path.relative_to(PROJECT)}', flush=True)
        self._advance(5, 'Verifying the PDI and debug probes')
        _verify_image()
        self._step('program', 0)
        self.phase = 1

    def _step(self, stage, required, args=()):
        if self.phase < required:
            raise RuntimeError(f'Run the earlier cells in order before {stage}.')
        directory = _fresh_dir(self.path, stage)
        argv = [VIVADO, '-mode','batch','-notrace','-nojournal','-log','vivado.log',
                '-source',HERE/'step.tcl','-tclargs',stage,self.cable,*map(str,args)]
        with _access() as lock:
            owner = RUNS / '.current'
            if stage == 'program':
                owner.unlink(missing_ok=True)
            elif not owner.exists() or owner.read_text() != self.path.name:
                raise RuntimeError('This notebook no longer owns J31. Start from step 1.')
            print(f'Running {stage} over JTAG…', flush=True)
            self._advance(10, 'Starting Vivado')
            text = _command(argv, directory, 'console.txt', 420, lock, self._advance)
            if f'STAGE_OK {stage}' not in text.splitlines():
                raise RuntimeError(f'Vivado did not confirm {stage}. Check {directory}/console.txt')
            if stage == 'program':
                match = re.search(r'^J31_TARGET (\S+)$', text, re.M)
                if not match or 'SCU200 DONE=1' not in text.splitlines():
                    raise RuntimeError('Failed to confirm the SCU200 cable and DONE status.')
                self.cable = match[1]
                owner.write_text(self.path.name)
        for line in text.splitlines():
            if line.startswith(('SCU200 DONE', 'CAMERA ', 'PROFILE ', 'J31 CSI-2', 'SETTINGS ', 'DDR ', 'FRAME ')):
                print(line)
        return directory, text

    def identify(self):
        self._step('identify', 1)
        self.phase = max(self.phase, 2)

    def configure(self):
        self._step('configure', 2)
        self.phase = 3

    def capture(self, mode, settings=None):
        if mode not in ('bars','normal','calibrated'):
            raise ValueError('Select bars, normal or calibrated.')
        if (settings is not None) != (mode == 'calibrated'):
            raise ValueError('Supply calibration codes only for calibrated captures.')
        args = [int(settings[k]) for k in SETTINGS] if settings is not None else []
        directory, text = self._step(mode, 3, args)
        packets = {int(i):int(n) for i,n in re.findall(r'J31 D(\d) PHY=.*? packets=(\d+)', text)}
        if set(packets) != {0,1,2,3} or min(packets.values()) < 1 or 'DDR overwritten=6' not in text:
            raise RuntimeError(f'Fresh capture could not be verified. See {directory}/console.txt')
        print('D0–D3 packets   ' + '   '.join(str(packets[i]) for i in range(4)))
        frame = directory / f'{mode}.i420'
        if frame.stat().st_size != 3285360:
            raise RuntimeError('Incomplete DDR readback')
        self._advance(96, 'Decoding and checking the image')
        png = frame.with_suffix('.png')
        sp.run([FFMPEG,'-nostdin','-v','error','-n','-f','rawvideo','-pixel_format','yuv420p',
                '-video_size','2028x1080','-colorspace','bt709','-color_range','tv',
                '-i',frame,'-frames:v','1',png], check=True, timeout=30)
        rgb = cv2.cvtColor(cv2.imread(str(png)), cv2.COLOR_BGR2RGB)
        if rgb.shape != (1080,2028,3):
            raise RuntimeError('Unexpected decoded dimensions.')
        # This 2x2 binned mode shows the first four bars of the sensor pattern.
        centers = [np.median(rgb[:,x-60:x+60], axis=(0,1)) for x in (253,760,1267,1774)]
        is_bars = np.allclose(centers, [[255,255,255],[255,255,0],[0,255,255],[0,255,0]], atol=18)
        if mode == 'bars' and not is_bars:
            raise RuntimeError(f'Expected white, yellow, cyan and green. Inspect {png}.')
        if mode != 'bars' and is_bars:
            raise RuntimeError('Sensor pattern still present. Repeat the sensor setup and scene capture.')
        if is_bars:
            print('Verified white, yellow, cyan and green in the DDR frame.')
        meta = dict(mode=mode, packets=packets, frame_bytes=frame.stat().st_size,
                    sha256=hashlib.sha256(frame.read_bytes()).hexdigest(),
                    settings=dict(zip(SETTINGS,args)) if args else None)
        frame.with_suffix('.json').write_text(json.dumps(meta,indent=2)+'\n')
        self._advance(98, 'Preparing the preview')
        return Capture(frame, png, rgb, meta)


class Capture:
    def __init__(self, raw, png, rgb, info):
        self.raw, self.png, self.rgb, self.info = raw, png, rgb, info

    def show(self):
        from IPython.display import display, Image
        print(f'{self.png.relative_to(PROJECT)}  ·  {self.raw.name}')
        preview = cv2.resize(self.rgb, (1014,540), interpolation=cv2.INTER_AREA)
        ok, img = cv2.imencode('.jpg', cv2.cvtColor(preview, cv2.COLOR_RGB2BGR),
                               [cv2.IMWRITE_JPEG_QUALITY, 94])
        if not ok:
            raise RuntimeError('Could not encode preview.')
        display(Image(data=img.tobytes(), format='jpeg', width=950))
