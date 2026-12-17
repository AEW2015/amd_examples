# Seven-camera I420 in Vivado 2026.2

The KU040 sends a four-camera I420 mosaic over Gigabit Ethernet. The SCU200 combines it with three local camera streams for PCIe transfer. [Generate the two projects](#build-from-source) and choose **Open Block Design** in each Vivado window. Each FPGA has one editable diagram. Expand a blue hierarchy with **+** or right-click a module reference and choose **Go To Source** to read its RTL. Vivado generates the top-level wrapper.

| FPGA | Expand first | Catalog IP instances | RTL instances | Distinct RTL references | RTL files |
| --- | --- | ---: | ---: | ---: | ---: |
| [KU040](ku040/README.md) | PCam_A through PCam_D | 27 | 13 | 7 | 12 |
| [SCU200](scu200/README.md) | IMX477_J31, IMX219_J26, OV5640_PMOD | 44 | 18 | 12 | 23 |

The SCU200 also uses one inline concatenation to join five interrupts. Counts include repeated instances. They exclude hierarchy containers, generated internals of catalog IP and XPM macros used inside RTL. Supporting source modules live under the referenced modules. No user-written board wrapper connects separate diagrams.

[Two-page overview](seven-camera-i420.pdf) · [KU040 SVG](ku040_catalog.svg) · [SCU200 SVG](scu200_catalog.svg) · [Cell inventory and RTL paths](ip-inventory.csv)

## Where the IP is used

The two projects use 71 catalog IP instances and 31 RTL module references across 35 local RTL source files. These counts describe the block designs. Only synthesis can establish the resource cost.

| Where to look | Change |
| --- | --- |
| KU040 → PCam_A through PCam_D | Four AXI Traffic Generators replace eight RTL register sequencers. Each programs Video Demosaic and VPSS through two AXI4-Lite ports. |
| SCU200 → IMX477_J31 and IMX219_J26 | Two AXI Traffic Generators replace two control SmartConnect instances and the setup state machines embedded in the camera adapters. The register programs are generated from Tcl. |
| SCU200 → all three camera groups | Three independent-clock AXI4-Stream Data FIFOs expose buffering that was previously inside the adapters. The adapters still report sensor faults and overflow. |
| SCU200 → I420_Playout | AXI DataMover reads LPDDR5. A fourth AXI4-Stream Data FIFO holds each row until the memory status arrives. The remaining controller schedules rows and releases frame slots. |
| SCU200 → J17_and_DMA | A Block Memory Generator stores Ethernet records with a 64-bit write port and a 256-bit read port. The receiver commits a record only after its FCS passes. |

For a first walkthrough, expand **PCam_A** and trace **A_ISP_Init** to the two video cores. On the SCU200, trace **IMX477_J31** to **LPDDR5_Store**, then inspect **Planar_DMA** and **Row_FIFO** in **I420_Playout**. The OV5640 on PMOD supplies YUV, so it bypasses Bayer processing.

The remaining RTL handles tasks such as lane tuning for the translated LVDS receivers, sensor-specific crop and recovery, chroma averaging, slot ownership, the four-camera mosaic, PCR1 records and the existing PCIe ring protocol. Small logic stays inside those modules. A future Video Frame Buffer Write experiment would have to reproduce the current planar layout, chroma samples, padding and recovery when a camera cannot pause.

## Follow a frame

1. On the KU040, open a PCam group. The FMC receiver feeds Video Demosaic, the VPSS color converter and two block memories. Four camera tiles form one I420 mosaic. PCR1 and the AXI4-Stream packet FIFO feed Eth1.
2. The physical link runs from KU040 Eth1 to SCU200 J17 over 1 GbE. The KU040 cameras share one mosaic, so the host separates their tiles.
3. On the SCU200, both MIPI groups have their own CSI-2 receiver, Video Demosaic and VPSS. The PMOD camera already supplies YUV. Its parallel input is scaled from 960 × 540.
4. Each of the three local writers has its own port into the LPDDR5 SmartConnect. I420_Playout reads completed slots. J17_and_DMA combines the local frames and the Ethernet records for the USB4_PCIe group.
5. The host sees four tagged I420 streams carrying seven views. Each stream has a 1920 × 1080 visible area and 1920 × 1088 storage. A frame occupies 3,133,440 bytes. The mosaic does not give each PCam an independent 1080p raster.

## Build from source

Use Linux with Vivado 2026.2, Kintex UltraScale and Spartan UltraScale+ device support, the SCU200-P 1.1 board preset (`xilinx.com:scu200_p:part0:1.1`), and native GCC headers and libraries for LPDDR5 MemGen. The Tcl scripts use relative paths. Keep both board directories intact and run these commands from `seven_camera_i420/vivado/boards` in a fresh checkout.

```sh
vivado -mode batch -source ku040/build.tcl
vivado -mode batch -source scu200/build.tcl
python3 check_designs.py
```

Open each project in a separate Vivado window. The following commands assume the default output locations.

```sh
vivado -mode gui -source open.tcl -tclargs ku040 &
vivado -mode gui -source open.tcl -tclargs scu200 &
```

The generators create `ku040/project/ku040_catalog.xpr` and `scu200/project/scu200_catalog.xpr`. They require new output directories. On subsequent visits use the GUI commands directly. To generate a second copy, append `-tclargs /absolute/path/to/new/directory` to a batch command and open its XPR manually. The checker and launchers expect the default locations.

Each generator validates its diagram, generates IP products and selects the wrapper. Vivado may show internal block designs under generated IP output directories. The user diagrams are the two files in the respective `.srcs/sources_1/bd` directories.

## Verification

The checker verifies the saved diagrams, selected connections, writer bases, memory firmware and source bindings, then regenerates the CSV. It checks the generated D-PHY, CSI-2 controller and video bridge for each sensor. Expect two lanes at 900 Mb/s each for J31 and two at 912 Mb/s each for J26. The [standalone IMX477 project](../imx477-ip-only-4lane/) uses four lanes and separate controls.

Run these simulations from this directory without Vivado or hardware using Python 3, Tcl 8.6 and Icarus Verilog 12. They use synthetic inputs and temporary files.

```sh
tclsh ku040/tests/start_mock.tcl
tclsh scu200/control/mock.tcl
bash ku040/tests/check.sh
bash scu200/tests/isp/run.sh
python3 tests/interop.py
python3 scu200/tests/run.py --full
```

The [cross-board test](tests/README.md) checks six Ethernet frames, including a deliberately corrupted FCS. The [SCU200 frame-store and DMA checks](scu200/tests/README.md) compare 9,551,872 bytes of modeled DMA traffic. See also the [KU040 checks](ku040/README.md), [DataMover read test](scu200/tests/reader/README.md), [clock crossing test](scu200/tests/crossing/README.md) and [SCU200 ISP tests](scu200/tests/isp/README.md).

Both XPRs were reopened. All reported IP were current. Each board's real RTL and generated wrapper elaborated with the catalog IP represented by its interface declarations. The temporary declarations stay outside the projects. Full synthesis of the catalog blocks, place and route, timing closure and hardware validation remain open. Direct RTL elaboration before the out-of-context IP runs can report missing IP modules. Use **Run Synthesis** for a full build.

Camera control scripts are separate from project creation. They expect a programmed device with the corresponding probe file. Their tests use mocked VIO. The 12-bit camera configuration still needs an end-to-end pixel check. The register tests used generated peripherals and an 8-bit CSC fixture.
