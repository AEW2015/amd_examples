# Seven cameras on two FPGAs

Follow uncompressed I420 from a Bayer sensor to a notebook. Four cameras share one mosaic. Three more arrive as independent streams. The notebook turns those four streams into seven views.

**[Read the illustrated guide on GitHub](GUIDE.md)** · [Download this branch as a ZIP](https://github.com/AEW2015/amd_examples/archive/refs/heads/seven-camera-i420-lab.zip)

![Two FPGAs deliver four I420 sources to a notebook with seven views](figures/data-path.svg)

## Open a board design

| Project | What to trace | Diagram |
| --- | --- | --- |
| [KU040 transmitter](vivado/boards/ku040/) | Four PCams → one I420 mosaic → 1 GbE | [KU040 SVG](vivado/boards/ku040_catalog.svg) |
| [SCU200 host](vivado/boards/scu200/) | Two two-lane MIPI cameras and one PMOD camera → LPDDR5 → PCIe, joined by the incoming mosaic | [SCU200 SVG](vivado/boards/scu200_catalog.svg) |
| [Standalone SCU200 IMX477](vivado/imx477-ip-only-4lane/) | Four-lane J31 RAW12 → Bayer → I420 snapshot in LPDDR5 → JTAG readback | [IMX477 PDF](vivado/imx477-ip-only-4lane/imx477-4lane.pdf) |

Use the [two-board build instructions](vivado/boards/#build-from-source) for seven cameras. Each FPGA has one editable block design. The [two-page PDF](vivado/boards/seven-camera-i420.pdf) shows both. The standalone four-lane project uses 13 catalog blocks and has its own sensor settings. Keep each project's control scripts with its corresponding design.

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
| Capture IMX477 bars, a normal scene and a calibrated scene | [Setup](vivado/imx477-ip-only-4lane/#run-the-six-step-notebook) · [Six-step notebook](vivado/imx477-ip-only-4lane/IMX477-J31-four-lane.ipynb) | Inspect the saved examples offline. For live stills use an SCU200, four-lane J31 camera and Vivado. |
| Inspect 20 IP instances in five block designs | [Vivado instructions](vivado/README.md) · [IP settings](vivado/ip-index.csv) | Bash, Tcl 8.6 and Python for offline checks. Licensed Vivado for generation |
| Inspect a MicroBlaze V UART program | [Software lab](software/README.md) | Bare-metal RISC-V GCC and binutils |

## What has been tested

Vivado 2026.2 validated the board designs. The [two-board verification notes](vivado/boards/#verification) cover the RTL interfaces, Ethernet records and DMA models. Full synthesis, timing closure and board operation remain unverified for those two-board revisions. Live seven-camera mode requires a compatible PCR1 device and driver. The repository omits programming images and the host driver.

The [standalone four-lane design](vivado/imx477-ip-only-4lane/#hardware-results) ran on an SCU200 Rev B. Two notebook sessions each captured three I420 stills over JTAG. The standalone design has no PCIe interface.

The introductory exercises use five independent subsystems. Vivado 2026.2 reopened and validated all five with `xcku040-fbva676-1-c` in both roles and digital video inputs. The replay compares a synthetic simulation frame against bytes recovered from host memory. The notebook starts with test cards and has a separate mock live-input test.

## Contributing to the guide

Edit [GUIDE.md](GUIDE.md) and run `python3 render_guide.py` with `markdown-it-py` 3 or newer installed. Run `python3 render_guide.py --check` to compare the offline guide to its inputs.

See the [repository license](../LICENSE) and the [sensor source notices](vivado/README.md#sensor-source-notices). Vivado and its IP catalog are separate tool dependencies.
