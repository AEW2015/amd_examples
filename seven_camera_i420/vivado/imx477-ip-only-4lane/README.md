# Four-lane IMX477 on SCU200 J31 using only Vivado IP

[Generate the project](#recreate-in-a-new-directory) in Vivado 2026.2. Open `project/imx477_ip_only_4lane.xpr` and choose **Open Block Design**. This standalone design takes a still from one camera. For live PCIe transport, see the [seven-camera pair](../boards/README.md).

[Six-step notebook with saved previews](IMX477-J31-four-lane.ipynb) · [Live setup](#run-the-six-step-notebook) · [Zoomable diagram](imx477-4lane.pdf) · [SVG](imx477-4lane.svg) · [13 IP instances](ip-inventory.csv)

![Native Vivado IP Integrator diagram](imx477-4lane.svg)

The project captures one still into LPDDR5. All 13 blocks are AMD catalog IP. Vivado creates the top wrapper and I²C buffers. There is no custom synthesizable RTL, CPU or embedded application. Tcl on the host configures the sensor and video IP over JTAG. The SystemVerilog files under `tests` are simulation fixtures and are excluded from the project.

## Four-lane setup

The project targets a four-lane IMX477 board such as the [Arducam B0270 IR-cut camera](https://www.arducam.com/arducam-high-quality-ir-cut-camera-for-raspberry-pi-12-3mp-1-2-3-inch-imx477-hq-camera-module-with-6mm-cs-lens-for-pi-4b-3b-2b-3a-pi-zero-and-more.html) on J31. Use a compatible 22-to-22-pin ribbon wired through D2 and D3. A 15-pin adapter carries just D0 and D1. The tested Rev B setup carried packets on all four data lanes. The board preset supplies LPDDR5 and reset. The CSI-2 receiver settings and [J31 constraints](j31.xdc) supply the camera pin mapping.

| Pair | J31 pins P/N | SCU200 package P/N |
| --- | --- | --- |
| Clock | 14 / 15 | Y27 / Y28 |
| D0 | 20 / 21 | U26 / T26 |
| D1 | 17 / 18 | Y29 / Y30 |
| D2 | 11 / 12 | W26 / V26 |
| D3 | 8 / 9 | W30 / V30 |

The mapping uses SCU200 schematic 038-05233-01-B4 sheet 22 and the RevB1 XDC for bank 45. Check board revision before use.

**Bandwidth.** This mode preserves the nominal total of 1.8 Gb/s. The sensor sends 450 Mb/s on each of four lanes. The [PG232 video clock calculation](https://docs.amd.com/r/en-US/pg232-mipi-csi2-rx/video_aclk-Calculation) gives a minimum of 75 MHz with two RAW12 pixels per clock. The diagram retains 100 MHz. A faster four-lane mode would require a separate sensor and clocking design.

**Sensor.** The profile assumes a 24 MHz camera reference. It uses the [four-lane IMX477 driver settings](https://github.com/Kurokesu/imx477-rpi-driver/blob/f7a1bd34ffc1461362c393fc3582197efbed7daa/imx477.c#L1577-L1600) and [PLL calculation](https://github.com/Kurokesu/imx477-rpi-driver/blob/f7a1bd34ffc1461362c393fc3582197efbed7daa/imx477.c#L2021-L2048) with the existing J31 raster. The host checks the following registers in standby.

| Register | Setting | Meaning |
| --- | --- | --- |
| 0x0114 | 0x03 | Four data lanes |
| 0x030B, 0x030D, 0x030E–F | 4, 2, 150 | Output clock divider, predivider and multiplier |
| 0x0808 | 0x00 | Automatic D-PHY timing |
| 0x0820–23 | 0x07080000 | 1800 Mb/s aggregate in 16.16 format |
| 0x0112–13 | 0x0C0C | RAW12 |

**Receiver.** Both `DPY_LINE_RATE` and `C_HS_LINE_RATE` are set explicitly. Run [check_project.py](check_project.py) to verify the delivered D-PHY, CSI-2 controller and video format bridge independently of the top-level configuration. Keep the four-lane control scripts paired with this XPR.

## Walk through the diagram

1. At **J31_CSI2**, inspect the MIPI CSI-2 RX Subsystem and integrated D-PHY. J31 uses bank 45, four 450 Mb/s data lanes and the existing 2028 × 1080 RAW12 sensor profile.
2. Follow **video_out** into **RAW12_Video**. The AXI4-Stream Subset Converter passes the two 12-bit pixels per beat unchanged, keeps start of frame and end of line, supplies valid byte qualifiers and removes unneeded routing metadata.
3. Open **Bayer_RGB**. Video Demosaic interpolates RGGB samples to two RGB pixels per clock with 12 bits per component. The resulting AXI4-Stream bus is 72 bits wide.
4. Open **RGB_to_YUV420**. The Video Processing Subsystem uses the color conversion topology with 4:2:0 support. [video.tcl](control/video.tcl) selects RGB input, YCbCr 4:2:0 output, a full-frame window and the BT.709 limited-range matrix.
5. Inspect **Write_I420** and follow its 128-bit AXI memory interface through **Frame_Bus** to **LPDDR5**. Memory format 41 stores the upper eight bits of each component as separate Y, U and V planes. See [AMD PG278 on matching memory and stream formats](https://docs.amd.com/r/en-US/pg278-v-frmbuf/Memory-Video-Format-0x0028-Register).
6. Trace **Host_JTAG → Controls** to **Sensor_GPIO**, **Sensor_IIC** and the video register ports. The host can read memory through **Frame_Bus** too. **Sensor_Clocks** supplies 100 MHz for video and AXI, and 200 MHz for the D-PHY. **System_Reset** synchronizes reset.

The width limit of 2048 in the core dialogs is the configured capacity. Active width is 2028. The capture preserves the sensor's full line. The earlier pipeline's black-level subtraction, camera-specific color tuning and hardware center crop are absent. Expect differences in shadow levels and color. This design has no PCIe, Ethernet or seven-camera scheduling. JTAG is intended for still-image inspection.

## Recreate in a new directory

Run these commands from `seven_camera_i420/vivado/imx477-ip-only-4lane` in a fresh checkout. Use Vivado 2026.2 with the SCU200-P 1.1 board preset, Spartan UltraScale+ device support and the native GCC tools required by LPDDR5 generation.

```sh
vivado -mode batch -source build.tcl
python3 check_project.py
vivado -mode gui -source open.tcl
```

[build.tcl](build.tcl) creates `project/`, validates the interfaces with [verify.tcl](verify.tcl), generates the IP products and selects the wrapper. If that directory already exists, open its XPR or pass `-tclargs /absolute/new/path` to the batch command. For that case supply the same path to `check_project.py` and open the XPR directly. The generator uses the board preset for the memory and the reset button. [j31.xdc](j31.xdc) assigns the camera and differential reference clock pins.

## Run the six-step notebook

Open [IMX477-J31-four-lane.ipynb](IMX477-J31-four-lane.ipynb) to inspect the three saved images without connecting a board. For a live run, use Linux with Python 3.10 or newer, FFmpeg and Vivado 2026.2. Run the commands below from this directory after [generating and checking the project](#recreate-in-a-new-directory). Close the project in the GUI first.

```sh
vivado -mode batch -source implement.tcl
python3 -m pip install -r ../../requirements.txt
python3 -m unittest discover -s notebook -v
```

[implement.tcl](implement.tcl) launches synthesis and implementation and exports `build/j31.pdi`, `build/j31.ltx` and `build/image.sha256`. For a custom project directory, pass the same `-tclargs /absolute/new/path` as for the generator. Review `build/timing.rpt`, `build/drc.rpt` and `build/io.rpt`. If LPDDR5 generation fails, check the first compiler error in the PHY's `MemGen.log`. The native GCC toolchain needs the host C headers and libraries. Keep their search paths separate from the RISC-V firmware compiler.

**Use an idle SCU200 with any PCIe endpoint safely detached.** Programming replaces the running image in volatile memory. The public notebook refuses a detected active seven-camera driver and leaves PCIe management to the host. Connect the IMX477 on J31 and close other Hardware Manager sessions using this target.

Start a local hardware server in a Vivado terminal and leave it running. If a server is already listening on this port, use that one.

```sh
hw_server -s tcp:127.0.0.1:3121
```

In a second terminal with the same Vivado environment, start Jupyter from this directory. The kernel must be able to run `vivado` and `ffmpeg`. Set `VIVADO` and `FFMPEG` to absolute executable paths if needed.

```sh
python3 -m jupyterlab IMX477-J31-four-lane.ipynb
```

| Cell | What to look for |
| --- | --- |
| 1 · Program | With one target, leave `CABLE = "auto"`. With several, use the last component of the SCU200 target name. Expect DONE high and one JTAG AXI master. |
| 2 · Identify | Read IMX477 ID `0x0477` at I²C address `0x1A`. |
| 3 · Configure | Write the two sensor tables and verify four-lane RAW12 timing in standby. |
| 4 · Color bars | Check white, yellow, cyan and green bars downloaded from LPDDR5. |
| 5 · Normal scene | Disable the pattern and meter a chart with a neutral patch near the center. |
| 6 · Calibrated scene | Apply exposure, gain and color matrix settings, then capture a fresh frame and compare the RGB spread. |

The [Python helper](notebook/j31_lab.py) keeps one progress bar per cell. The [Tcl controller](notebook/step.tcl) reports completed register writes and memory bursts. Each still includes a 3,285,360-byte I420 file, full-resolution PNG and JSON record in `notebook-runs/`. Step 6 leaves the four-lane design loaded with the camera in standby. Repeat steps 5 and 6 together if the lighting changes. The [calibration](notebook/calibration.py) estimates white balance from the scene. Use a known reference chart and controlled light for accurate profiling.

## Test before using a camera

```sh
tclsh control/mock_sensor.tcl
tclsh tests/readback.tcl
tclsh tests/notebook.tcl
bash tests/csc/run.sh
bash tests/chain/run.sh
```

The first three checks need only Tcl 8.6. The [CSC test](tests/csc/README.md) and [connected pixel test](tests/chain/README.md) use generated IP products and require the Vivado and Vitis 2026.2 environments. The CSC test also needs Icarus Verilog. To run the full-height writer test independently, use an empty scratch directory.

```sh
root="$PWD"
testdir=$(mktemp -d)
(cd "$testdir" && vivado -mode batch -source "$root/tests/writer_native.tcl")
```

| Test | Verified result |
| --- | --- |
| Vivado validation and reopen | One editable BD, 13 catalog instances, no locked IP, 16 explicit package assignments and four LPDDR5 firmware or configuration products |
| Connected Bayer → CSC → writer | Synthetic 2028 × 32 RAW12 stripes, 32,448 pixel pairs per interface, 43,008 interior color bytes checked to ±2 codes, 2,635 stalled cycles |
| CSC | Six 2028 × 8 frames, 48,672 pixel pairs, including odd and even lines, and 8,852 stalled cycles |
| Writer | 2028 × 1080, all 3,285,360 active bytes matched, 87,804 stalled cycles |
| Sensor and download models | 394 table writes, 21 standby readbacks, rejection of a two-lane image or an idle D0–D3 lane, both burst word orders, 3,240 bursts per frame and simulated CRC rejection |

See the [test results](tests/results/) for the recorded pass summaries. The connected test begins at the demosaic input and uses modeled memory. The native-height test exercises the writer separately.

## Hardware results

On December 17, 2026, the four-lane design ran on an SCU200 Rev B with an IMX477 on J31. The routed design had +2.257 ns setup and +0.010 ns hold slack on constrained paths. External timing coverage was incomplete, including D-PHY low-power inputs. Review the timing and I/O reports for your build.

Across [two six-step sessions](tests/results/notebook.json), every still recorded 1,084 packets on each lane. The spread between metered red, green and blue values fell from 97 to 1 code in the first run and from 95 to 2 in the second. The notebook uses a 200 ms frame interval for each shot to give JTAG time to stop the sensor, then restores 2,334 lines in standby. These measurements cover still capture. Continuous frame rate was not measured.

The saved previews and measurements came from the lab workstation. The repository version uses an existing local hardware server in place of the lab's adapter and driver management scripts. The portable launcher was checked with recorded data offline.

## Single snapshot after implementation

This is an alternative to the notebook for a single uncalibrated still. Programming this image replaces any running multi-camera design and removes its PCIe endpoint. Use an idle board with that endpoint safely detached.

1. In Vivado run synthesis and implementation for `imx477_ip_only_4lane_wrapper`. Review timing and I/O reports, then generate the programming image and associated debug probes.
2. With an IMX477 on J31, program the SCU200 in Hardware Manager, select the SCU200 device and refresh it. The design should expose one JTAG-to-AXI master. Start from a fresh configuration for each one-shot experiment.
3. In the Vivado Tcl console, run the following commands. For a custom project location, replace the first line with `set root /absolute/path/to/imx477-ip-only-4lane` pointing to the source directory. Pick an unused output file.

```tcl
set root [file dirname [get_property DIRECTORY [current_project]]]
source [file join $root control capture.tcl]
imx::snapshot [current_hw_device] [file join $root j31-4lane.i420]
```

The script first checks that the [CSI-2 register](https://docs.amd.com/r/en-US/pg232-mipi-csi2-rx/Protocol-Configuration-Register) reports four maximum and four active lanes. It then waits for memory calibration, temporarily writes and restores two words at 0xB0340000 to identify burst order, checks the sensor ID (0x0477), and applies the sensor profile. It arms the writer first, starts the sensor, waits for completion and stops the sensor before downloading the frame. See [AMD PG232 on CSI-2 core control](https://docs.amd.com/r/en-US/pg232-mipi-csi2-rx/MIPI-CSI-2-RX-Controller-Core-Programming) and [PG090 on the AXI IIC dynamic start sequence](https://docs.amd.com/r/en-US/axi_iic/Start-and-Repeated-Start-Sequence).

The receiver has its D-PHY registers enabled. The script compares the high 16 bits of [each lane status register](https://docs.amd.com/r/en-US/pg202-mipi-dphy/DL_STATUS-Register) at 0x4100101C, 0x41001020, 0x41001024 and 0x41001028 before and after streaming. All four packet counters must advance. The host rejects CSI errors, stale lanes and timeouts before saving a file. A positive counter change on each lane is evidence of traffic. Inspect the resulting image for pixel order and color fidelity as well.

| Plane | Memory base | Rows | Stride in bytes | Active bytes per row |
| --- | --- | ---: | ---: | ---: |
| Y | 0xB0000000 | 1080 | 2048 | 2028 |
| U | 0xB021C000 | 540 | 1024 | 1014 |
| V | 0xB02A3000 | 540 | 1024 | 1014 |

The host removes stride padding. A native output file should contain 3,285,360 bytes. From the project root, use FFmpeg for a native PNG or the centered 1920 × 1080 view. The latter removes 54 luma columns on both sides.

```sh
ffmpeg -f rawvideo -pixel_format yuv420p -video_size 2028x1080 -colorspace bt709 -color_range tv -i j31-4lane.i420 -frames:v 1 j31-4lane.png
ffmpeg -f rawvideo -pixel_format yuv420p -video_size 2028x1080 -colorspace bt709 -color_range tv -i j31-4lane.i420 -vf crop=1920:1080:54:0 -frames:v 1 j31-4lane-1080.png
```

The sensor tables in [control](control/) retain their Linux [GPL-2.0-only](../GPL-2.txt) source notices.
