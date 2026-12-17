# Seven cameras on two FPGAs

Build five Vivado IP Integrator diagrams and follow a pixel all the way to a notebook. Start with a saved 320 × 240 simulation frame. By the end you should be able to spot a swapped color channel, a misplaced chroma plane, a damaged packet and a frozen camera tile.

All commands run from `seven_camera_i420/`. Open `guide.html` after downloading the example for an interactive version. The [setup page](README.md) lists the tools for each exercise.

## 1. Draw the four streams

![Seven camera views carried by four I420 sources](figures/data-path.svg)

Trace camera B with a finger. It shares a capture FPGA with A, C and D. Each contributes a tile to one mosaic. The design goal is to carry that mosaic over Gigabit Ethernet to the host-facing FPGA, where three local cameras join it. PCIe carries **four independent frame sequences** to the computer. The notebook splits the first one into four tiles.

The exercises below use five small diagrams so you can inspect one interface at a time. To see the same camera system wired across two FPGAs, open the [two-page board diagram](vivado/boards/seven-camera-i420.pdf) and follow the [board project instructions](vivado/boards/README.md). Trace a tile from **PCam_A** through **Mosaic_I420** to **Eth1_RGMII**. On the second page, find **J17_and_DMA** and follow it to **USB4_PCIe**. The board project uses a PCIe hard endpoint with a custom DMA engine. The PCIe exercise below uses XDMA.

For a single camera, open the [four-lane IMX477 diagram](vivado/imx477-ip-only-4lane/imx477-4lane.pdf) and [project guide](vivado/imx477-ip-only-4lane/README.md). Count the four data pairs at J31 and follow **Write_I420** to LPDDR5. This project reads stills through JTAG. The seven-camera system keeps J31 in two-lane mode and uses PCIe.

**Predict the load.** At 30 frames per second, a padded mosaic with 3,133,440 bytes per frame needs about 752 Mb/s of image data before packet overhead. Four such streams need about 376 MB/s in aggregate. Explain why the three local sources join after the Ethernet link.

## 2. Recreate the two projects

Start with the offline recipe checks. They inspect the Tcl descriptions, the RGB bridge and the packet packing rules.

```bash
bash vivado/generate-projects.sh --check
```

Look for `RECIPE_PASS`, `SLICE_PASS` and `PACKET_PASS`. If you have Vivado with the KU040 device and the required IP, load its environment and run the next block. The same part in both roles makes this exercise independent of board presets.

```bash
part=xcku040-fbva676-1-c
out="$(mktemp -d)/projects"
echo "$out"
bash vivado/generate-projects.sh "$part" "$part" "$out"
```

Open `capture/capture.xpr` and `host/host.xpr` under the printed directory. Expand **Sources → Design Sources**, double-click each block design and use **Validate Design** or **F6**. In the console logs find one `REOPEN_PASS` per row.

| Project | Block design | Cells | Start tracing at |
| --- | --- | ---: | --- |
| Capture | `quad_video` | 8 | `camA_RAW` |
| Capture | `packet_tx` | 2 | `PACKET_IN` |
| Host | `local_video` | 5 | `sensor0_RAW` and `YUYV_IN` |
| Host | `planar_video` | 3 | `VIDEO_IN` |
| Host | `pcie_stream` | 2 | `TO_HOST` |

Vivado 2026.2 validated these five diagrams. A warning about the unset board part is expected for this part-based example. Investigate other warnings, especially port widths, clocks and addresses. Validation alone cannot establish that a design will meet timing or work on a board.

**Try it by hand.** Create a new RTL project with the same part, skip sources and constraints, then select **Create Block Design → Add IP**. Rebuild one row at a time. Use the [IP index](vivado/ip-index.csv) to check the instance versions and settings and [the wiring recipes](vivado/designs.tcl) to compare connections. The pictures show example configurations. Labels and layout may vary by release.

## 3. Follow two Bayer samples

![Four parallel demosaic and color paths in IP Integrator](figures/four-paths.png)

1. Start with camera A. Add **Sensor Demosaic** and choose two samples per clock, RAW10 precision and maximum dimensions 1296 × 972. Two 10-bit samples fit in a three-byte stream transfer.
2. Add **Video Processing Subsystem** in color conversion mode. Match its precision, dimensions and pixels per clock. Connect the demosaic video output to its stream input.
3. Make the raw input, converted output and both AXI4-Lite control ports external. Use a 100 MHz video clock and active-low reset. Associate the interfaces with their clock and check every clock and reset pin.
4. Repeat for B, C and D. Each path needs its own controls. Verify eight control interfaces before you leave the diagram.

![Sensor Demosaic configuration controls](figures/bayer.png)

![Color conversion settings in Video Processing Subsystem](figures/csc.png)

In `local_video`, use 1920 × 1080 limits for both Bayer paths. The first takes RAW12 and the second RAW10. The third camera already supplies YUYV, so send its two-pixel words through a four-byte AXI4-Stream Data FIFO. Its external adapter must supply synchronous video framing and handle overflow.

The default raw ports begin after sensor reception. For a supported device, the [optional configuration](vivado/README.md) can insert two MIPI CSI-2 receivers. Choose legal lanes and a reference clock from your board documentation. Physical receivers and placement need their own validation.

**Color check.** Use a known color chart. Confirm the first red and blue sites after any crop or flip, set the correct Bayer phase, then check RGB lane order, the conversion matrix, range and U/V order. Change one setting at a time. A gray ramp tests range without depending on the hue of a patch.

## 4. Keep the correct eight bits

The 12-bit RGB exercise carries two pixels in 72 bits. The writer exercise takes two 8-bit RGB pixels in 48 bits. Write down the six component values in `123456789ABCDEF012`. Keep the high eight bits of **each** 12-bit component.

![An AXI stream component remapping example](figures/remap.png)

From most to least significant, concatenate `[71:64]`, `[59:52]`, `[47:40]`, `[35:28]`, `[23:16]` and `[11:4]`. Check your result and open the [standalone RTL bridge](vivado/rgb12_to_rgb8.v) to compare.

```bash
python3 exercises/pack-rgb.py 123456789ABCDEF012 124578ABDE01
```

A transfer occurs when both `TVALID` and `TREADY` are high. During a stall the producer holds data, frame start and line end steady. Keep `TUSER[0]` on the first pixel pair of the frame and `TLAST` on the last pair of every line.

If you try a catalog remapper, keep the diagram open, validate, generate output products and inspect the actual output port. In an earlier exercise a regenerated interface grew back to nine bytes. The downstream input here needs exactly six.

## 5. Lay out Y, U and V in memory

![Test pattern, color conversion and planar frame writer](figures/rgb-to-i420.png)

Open `planar_video`. Follow the test pattern generator through the converter into **Video Frame Buffer Write**. Enable `Y_U_V8_420` and use 8-bit components at two pixels per clock. Trace the three control buses separately from the memory master `FRAME_WRITE`. Its example 32 MiB window begins at `0xB0000000`. A parent design must supply the memory.

![Planar format selection in the frame buffer writer](figures/writer.png)

I420 stores one full-resolution luma plane followed by U and V at half width and half height. Every 2 × 2 group shares a U sample and a V sample. With a tight luma pitch of 320 bytes, calculate the starting offsets below.

| Plane | Dimensions | Offset | Length |
| --- | --- | ---: | ---: |
| Y | 320 × 240 | 0 | 76,800 |
| U | 160 × 120 | 76,800 | 19,200 |
| V | 160 × 120 | 96,000 | 19,200 |

**Buffer exercise.** Divide 256 KiB of block RAM into two 128 KiB slots. The frame occupies 115,200 bytes, leaving 15,872 bytes free in each slot. Give the writer one slot while the reader owns the other. Publish a slot only after the write completes and recycle it after the last read. Decide how to report a frame lost when neither slot is free.

For an integrated test, configure the writer dimensions, pitch, three addresses and runtime format 41. Arm the writer before starting the test pattern. Verify one complete frame before switching to pass-through video.

A tightly packed 1920 × 1080 frame takes 3,110,400 bytes. The notebook expects storage for 1920 × 1088, with U at byte 2,088,960 and V at 2,611,200. A formatter must provide the extra rows in each plane. Crop to 1080 visible lines after interpreting the padded layout.

## 6. Follow record 76 across the network

![Asynchronous packet FIFO and byte width converter](figures/packet-fifo.png)

In `packet_tx` connect an **AXI4-Stream Data FIFO** to a **Data Width Converter**. Set independent clocks, 100 MHz on the eight-byte input and 125 MHz on the output side. Use packet mode, depth 1,024, programmable full at 768, `TKEEP` and `TLAST`. Convert eight bytes to one on the transmit clock.

![Packet FIFO clock and depth choices](figures/fifo.png)

![Width conversion from eight bytes to one byte](figures/width.png)

The formatter supplies a 14-byte Ethernet header and a 1,024-byte PCR1 record. Here `TLAST` ends the packet. On transfer 130 only six bytes remain, so `TKEEP` is `0x3F`. A separate MAC adds the preamble, delimiter and frame check sequence.

Each PCR1 record begins with a 16-byte little-endian header. The fields are a four-byte marker, frame ID, image byte offset, payload length and flags. The last two fields use 16 bits each. The payload holds up to 1,008 bytes. Bit 0 marks the last record.

Open `replay/packet-viewer.html` locally or use the embedded viewer in the offline guide. Select record **76** and sample offset **188**. The eight bytes should cross from Y into U. Record 95 crosses into V. Record 114 holds 288 valid bytes and 720 bytes of padding.

```bash
python3 replay/check.py
python3 replay/test_corruption.py
python3 -B replay/make-viewer.py --check
```

The [saved simulation](replay/README.md) compares one writer frame, 115 wire packets and the recovered host records. Look for 115 valid checksums, three matching planes and six deliberate corruptions rejected. The replay tests byte order and contents. It cannot measure link throughput.

## 7. Cross PCIe and check the controller

![Streaming DMA endpoint with one channel in each direction](figures/pcie-stream.png)

In `pcie_stream` open **DMA/Bridge Subsystem for PCI Express**. Check Gen3 ×4 capability, AXI Stream mode and one channel per direction. Locate the reference clocks, active-low reset, link status, stream clock and stream reset.

Draw the missing connection from `FRAME_WRITE` to `TO_HOST`. The writer issues memory transactions. A reader must fetch a completed slot, form records, cross into the DMA clock domain and respect backpressure. An arbiter must preserve frame IDs and offsets independently for all four sources. A link-up indication alone proves none of those steps.

**Optional MicroBlaze V exercise.** In a separate sketch, connect a processor to 16 KiB of local instruction and data memory. Route its peripheral bus through an AXI interconnect to an input GPIO and UART Lite. Locate the reset address in [the linker script](software/bram.ld) and trace [startup](software/start.S) into [the C program](software/uart.c).

```bash
RISCV_PREFIX=riscv64-unknown-elf- bash software/build.sh
```

Inspect `uart.dis` and `uart.map` in the printed folder. With two stable GPIO samples of `0xA5` and a ready UART, predict the transmitted text and find the polling bound. The [software exercise](software/README.md) uses an imaginary address map and stops at compilation. Keep this ELF offline.

## 8. Open all seven views

```bash
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install -r requirements.txt
python3 -B test-viewer.py
python3 -m jupyterlab notebook-live/seven-camera-live-i420.ipynb
```

Run both cells with `LIVE_DEVICE = None`. Match the seven synthetic pictures below. The four 640 × 480 crops begin at x = 160 or 1120 and y = 30 or 570 in the visible mosaic. The three local pictures use the full visible frame.

| A | B | C | D |
| --- | --- | --- | --- |
| ![Tile A](notebook-live/preview/a.jpg) | ![Tile B](notebook-live/preview/b.jpg) | ![Tile C](notebook-live/preview/c.jpg) | ![Tile D](notebook-live/preview/d.jpg) |

| Local 1 | Local 2 | Local 3 |
| --- | --- | --- |
| ![Local 1](notebook-live/preview/local1.jpg) | ![Local 2](notebook-live/preview/local2.jpg) | ![Local 3](notebook-live/preview/local3.jpg) |

For an existing compatible Linux driver, follow the [live instructions](notebook-live/README.md). The host marks the mosaic with `0x8000` and the three local sources with `0x0100`, `0x0200` and `0x0300`. A separate assembler for each source prevents interleaved records from mixing frames. The display targets 30 updates per second.

## 9. Catch a frozen tile

```bash
python3 exercises/offline-luma.py
```

Read the saved counters from an earlier one-minute bench run. The mosaic delivered 1,800 complete frames, yet tile D repeated its luma 617 times. Its longest run was 60 repeats, about two seconds. Tile B had 35 isolated repeats. A healthy mosaic counter can hide an individual camera that stops updating.

**Lab hand-in.** Show your six RGB slices, mark the Y/U boundary in record 76 and explain how your proposed reader avoids overwriting a slot. Include the four source frame rates and the longest repeat run per view. For a live test, move a target in each camera's field of view. A static scene can also produce identical pixels.
