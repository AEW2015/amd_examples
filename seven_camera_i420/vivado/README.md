# Camera projects for Vivado

## Build the board designs

Choose a path in Vivado 2026.2. The Tcl generators create editable projects locally. The branch includes the sources, diagrams, constraints and tests.

| Design | Source and instructions | Diagram |
| --- | --- | --- |
| Seven cameras, one diagram per FPGA | [Build the pair](boards/README.md#build-from-source) · [KU040 Tcl](boards/ku040/build.tcl) · [SCU200 Tcl](boards/scu200/build.tcl) | [Two-page PDF](boards/seven-camera-i420.pdf) |
| One four-lane IMX477 on SCU200, catalog IP only | [Build the snapshot project](imx477-ip-only-4lane/README.md#recreate-in-a-new-directory) · [SCU200 Tcl](imx477-ip-only-4lane/build.tcl) · [Capture notebook](imx477-ip-only-4lane/IMX477-J31-four-lane.ipynb) | [IMX477 PDF](imx477-ip-only-4lane/imx477-4lane.pdf) |

The two SCU200 projects are separate configurations. Use two CSI-2 data lanes on J31 for the seven-camera pair, or four lanes for the standalone JTAG snapshot project. Both use the SCU200-P 1.1 board preset.

## Five camera subsystem diagrams

Follow a pair of pixels through each diagram and identify what must drive its external ports. The recipes create two part-based projects with five **independent** block designs. They stop at validation. A complete camera system still needs board logic, software and implementation.

## Try the offline exercises first

From the `seven_camera_i420` directory, use Bash, Tcl 8.6 and Python 3.9 or newer.

```bash
bash vivado/generate-projects.sh --check
```

- `RECIPE_PASS` covers all five recipes plus two optional configurations with dummy data. The Tcl recorder checks cell references, repeated connections, selected interfaces and the example memory window. It cannot check the vendor IP catalog or validate physical locations.
- `SLICE_PASS` checks all 72 one-bit inputs against the six slices in the standalone [RGB bridge](rgb12_to_rgb8.v). For `123456789ABCDEF012` expect `124578ABDE01`. The combinational bridge forwards ready, valid, frame start and line end. Use full, two-pixel RGB transfers on a shared clock. It is an optional exercise outside the generated diagrams.
- `PACKET_PASS` reconstructs 115,200 synthetic image bytes from 115 camera records in Python. Predict the last eight-byte transfer of a 1,038-byte Ethernet packet. The 130th transfer has six valid lanes, so TKEEP is `0x3F`. The last camera record carries 288 image bytes and 720 bytes of padding.

These offline checks inspect source descriptions and example data. In a separate Vivado 2026.2 test, all five diagrams reopened and passed validation using the default digital stream inputs. Vivado warned that the board preset was unset, as expected for part-based projects. That test excluded the optional physical camera receivers, board-specific placement, HDL simulation, implementation and hardware.

## Generate a private working copy

Use Linux with GNU coreutils and a licensed Vivado installation supporting both target devices and the IP versions in [designs.tcl](designs.tcl). Load your tool environment or set `VIVADO` to the executable. Supply complete part numbers from your local device catalog. The host part needs streaming XDMA with Gen3 ×4 support. The capture part needs the video and AXI stream IP. Both projects can use the same part if it supports all required cores.

```bash
read -r -p "Capture device part number " CAPTURE_PART
read -r -p "Host device part number " HOST_PART
OUTPUT="$(mktemp -d)/projects"
echo "$OUTPUT"
bash vivado/generate-projects.sh "$CAPTURE_PART" "$HOST_PART" "$OUTPUT"
```

Use a new output folder outside the checkout for each attempt. The launcher creates `capture/capture.xpr` and `host/host.xpr` under `$OUTPUT`. It saves a wrapper and Tcl export per diagram, reopens each project and requests validation again. Expect five `REOPEN_PASS` lines. For a failure inspect the corresponding `*-console.log` and project IP status report. Check catalog support, licenses and changed parameters before retrying.

Open each named design from **Sources → Design Sources**, then press **F6**. The first video wrapper is the default top in each project. Selecting it leaves the other diagrams separate.

The [IP index](ip-index.csv) lists all 20 top-level cells in the five default diagrams, including the interrupt tie-off. Each row gives the project, diagram, instance, vendor/library/name/version identifier (VLNV) and explicit parameter values saved in the block design. To regenerate it using standard Python after a build with `CAMERA_CONFIG` unset, run `python3 vivado/export-index.py "$OUTPUT" > "$OUTPUT/ip-index.csv"` from the example directory. Compare it with the reference using `diff -u vivado/ip-index.csv "$OUTPUT/ip-index.csv"`. The index omits paths, device metadata and settings inherited from IP defaults.

| Project | Diagram | Follow the signal |
| --- | --- | --- |
| Capture | `quad_video` | Four independent 1296 × 972 RAW10 paths. Connect packed three-byte inputs to Sensor Demosaic 1.1 and color-only Video Processing Subsystem 2.3 at two pixels per transfer. Check the eight separate AXI-Lite controls. |
| Capture | `packet_tx` | A 1,024-word asynchronous AXI4-Stream Data FIFO in packet mode accepts 64 bits at 100 MHz. A width converter delivers bytes at 125 MHz. The source supplies the 14-byte Ethernet header and 1,024-byte record. The external MAC supplies preamble and FCS. |
| Host | `local_video` | Two 1920 × 1080 paths use RAW12 and RAW10. A third, synchronous 32-bit YUYV AXI video input goes through a FIFO. The parallel sensor adapter must supply valid, frame start and line end, handle overflow and cross clock domains before this port. |
| Host | `planar_video` | A 48-bit two-pixel input feeds Video Test Pattern Generator 8.2, color and chroma conversion, then Video Frame Buffer Write 3.1 with `Y_U_V8_420` enabled. `FRAME_WRITE` maps 32 MiB at `0xB0000000`. Supply a memory controller and check that example range against your address map. |
| Host | `pcie_stream` | XDMA 4.2 exposes one channel per direction. Supply the two 100 MHz reference clock inputs and active-low reset, and use the exported stream clock and reset. A memory reader and packet source must drive `TO_HOST`. |

Video clocks are 100 MHz with active-low resets. Program the sensors, Bayer phases and color modes through your own controller. Begin the writer exercise with a test pattern. For live input, select pass-through and check the incoming RGB width before reducing precision. Set runtime dimensions, format 41, pitch and Y/U/V base addresses. A tightly packed 1920 × 1080 frame occupies 3,110,400 bytes. Wait for writer completion and keep the selected slot reserved until readback finishes.

## Optional local settings

The default inputs are digital RAW streams. For compatible devices, supply a local file through `CAMERA_CONFIG` before generation. The file contains whitespace-separated Tcl key/value pairs, read as data. Omit any unused key. Replace each placeholder with a value approved for your hardware.

```text
sensor0 {BANK CLOCK_BALL DATA0_BALL DATA1_BALL}
sensor1 {BANK CLOCK_BALL DATA0_BALL DATA1_BALL}
pcie_quad CATALOG_QUAD_NAME
```

Each sensor entry requests MIPI CSI-2 RX Subsystem 6.0 with a 200 MHz D-PHY reference, two lanes and two pixels per transfer. Use positive package balls and a numeric bank. The RAW12 example selects 900 Mb/s per lane and RAW10 selects 912 Mb/s. The optional PCIe value selects the transceiver quad. Check pin legality, clock resources and IP availability locally. Keep this file and generated projects private.

The five exercises leave physical I/O, clocks, reset sequencing, tile composition, frame storage, record formatting and MAC integration to the board designs. For example, video TLAST ends a line and packet TLAST ends a packet. Trace the new boundaries in the [KU040 packetizer](boards/ku040/rtl/pcr1_records.sv).

## Sensor source notices

The following files carry [GPL-2.0-only](GPL-2.txt) notices. The [repository license](../../LICENSE) applies to the original example code unless a file identifies another license.

- The IMX477 register tables in the [two-lane controls](boards/scu200/control/) and [four-lane controls](imx477-ip-only-4lane/control/) come from the Raspberry Pi Linux IMX477 driver. The tables are `common.regs` and `2028x1080.regs`. The four-lane common table changes PHY timing, lane count and the PLL output divider.
- The [PCam sensor script](boards/ku040/control/sensor.tcl) adapts the Linux OV5647 register table for the KU040.
