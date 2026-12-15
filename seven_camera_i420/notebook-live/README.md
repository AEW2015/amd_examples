# Seven I420 views

Run the [notebook](seven-camera-live-i420.ipynb) with its adjacent [Python helper](seven_camera_preview.py). The default setting, `LIVE_DEVICE = None`, generates a fixed test pattern for every view. No camera, FPGA or driver is required.

## Start offline

From the parent directory, use a Python 3 environment with the packages in `requirements.txt`.

```bash
python3 -m pip install -r requirements.txt
python3 -B test-viewer.py
python3 -m jupyterlab notebook-live/seven-camera-live-i420.ipynb
```

Run the settings cell and then the display cell. Expect four 640×480 tiles cropped from one mosaic and three independent 1920×1080 pictures. The preview scales each image to 384 pixels wide. Compare the labels, radial detail and grayscale ramps against the examples below.

| Tile A | Tile B | Tile C | Tile D |
| --- | --- | --- | --- |
| ![Tile A](preview/a.jpg) | ![Tile B](preview/b.jpg) | ![Tile C](preview/c.jpg) | ![Tile D](preview/d.jpg) |

| Local 1 | Local 2 | Local 3 |
| --- | --- | --- |
| ![Local 1](preview/local1.jpg) | ![Local 2](preview/local2.jpg) | ![Local 3](preview/local3.jpg) |

The offline test checks that the default notebook opens no device. It also interleaves four synthetic streams, checks every reconstructed byte and exercises the live display with a mock reader. Expect `OFFLINE_PASS`, `I420_PASS` and `MOCK_LIVE_PASS`. To regenerate the examples from the same test cards, run `python3 -B test-viewer.py --export`.

## Live input is optional

An existing Linux driver must supply PCR1 records through a readable device. Close other readers first. Set `LIVE_DEVICE` to that device's path as a quoted string and rerun both cells. The default run lasts 20 seconds. For continuous display use `RUN_SECONDS = None` and interrupt the cell to release the reader. Return `LIVE_DEVICE` to `None` for offline use.

The display targets 30 updates per second, with up to three frames of startup buffering. Set `BUFFER_FRAMES = 0` to show the latest available picture immediately. Set `ROTATE_LAST = True` to turn the third local view by 180 degrees. Display cadence depends on host and browser performance.

Each record contains a 16-byte little-endian header followed by up to 1,008 bytes of payload and padding to 1,024 bytes. The header fields are the four ASCII bytes `PCR1`, a 32-bit frame ID, a 32-bit byte offset, a 16-bit payload length and 16 flag bits. Bit 0 marks the final payload. Bit 15 identifies the mosaic with zero local ID. Local records clear bit 15 and use bits 9 and 8 for IDs 1 through 3. Other traffic is ignored.

Each source has its own frame assembler. The picture is planar Y, U, V with 1,920×1,088 luma samples, two 960×544 chroma planes and 3,133,440 bytes overall. The last eight luma rows and corresponding chroma padding are outside the visible picture. JPEG thumbnails are generated only for display.
