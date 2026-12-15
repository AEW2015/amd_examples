# Seven cameras on two FPGAs

Follow uncompressed I420 from a Bayer sensor to a notebook. Four cameras share one mosaic. Three more arrive as independent streams. The notebook turns those four streams into seven views.

**[Read the illustrated guide on GitHub](GUIDE.md)** · [Download this branch as a ZIP](https://github.com/AEW2015/amd_examples/archive/refs/heads/seven-camera-i420-lab.zip)

![Two FPGAs deliver four I420 sources to a notebook with seven views](figures/data-path.svg)

## Start without hardware

Extract the ZIP and open `seven_camera_i420/guide.html` in a browser. The pictures, IP index and interactive packet viewer work offline. GitHub displays the Markdown guide directly. To use Git instead, run the following commands from a new working directory.

```bash
git clone --single-branch --branch seven-camera-i420-lab https://github.com/AEW2015/amd_examples.git
cd amd_examples/seven_camera_i420
python3 replay/check.py
python3 replay/test_corruption.py
python3 exercises/offline-luma.py
```

Look for `FRAME_PASS bytes=115200` and six `REJECT_PASS` results. The last command shows why counting frames alone can miss a frozen tile. These three checks use only the Python standard library. Use Python 3.10 or newer for the full lab.

## Choose a lab

| Goal | Start here | What you need |
| --- | --- | --- |
| Trace one frame and damage a packet | [Replay](replay/README.md) | Python or a browser with gzip decompression |
| Display seven synthetic pictures | [Notebook setup](notebook-live/README.md) · [Notebook](notebook-live/seven-camera-live-i420.ipynb) | Python and [packages](requirements.txt) |
| Inspect 20 IP instances in five block designs | [Vivado instructions](vivado/README.md) · [IP settings](vivado/ip-index.csv) | Bash, Tcl 8.6 and Python for offline checks. Licensed Vivado for generation |
| Inspect a MicroBlaze V UART program | [Software lab](software/README.md) | Bare-metal RISC-V GCC and binutils |

## What has been tested

The two projects contain five independent subsystems. Vivado 2026.2 reopened and validated all five with `xcku040-fbva676-1-c` in both roles and digital video inputs. The replay compares a synthetic simulation frame against bytes recovered from host memory. The notebook starts with test cards and has a separate mock live-input test.

A deployable design still needs physical camera connections, board constraints, a top level, sensor control, buffering, mosaic and packet logic, Ethernet, host integration, timing closure and hardware testing. Live mode requires an existing compatible PCR1 device. The public example contains no board images or driver.

## Contributing to the guide

Edit [GUIDE.md](GUIDE.md) and run `python3 render_guide.py` with `markdown-it-py` 3 or newer installed. Run `python3 render_guide.py --check` to compare the offline guide to its inputs. See the repository [license](../LICENSE). Vivado and its IP catalog are separate tool dependencies.
