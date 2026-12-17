# SCU200 I420 host

[View the diagram](../scu200_catalog.svg) or [generate the two projects](../README.md#build-from-source). Open `project/scu200_catalog.xpr`, then `scu200_catalog.bd`. The design targets xcsu200p-sbva1024-2-e on the SCU200-P 1.1 preset.

![SCU200 block diagram with three local camera paths, LPDDR5, J17 ingress and PCIe](../scu200_catalog.svg)

| Group | Catalog IP and custom logic |
| --- | --- |
| IMX477_J31 and IMX219_J26 | Each uses a two-lane MIPI CSI-2 RX Subsystem, Video Demosaic, VPSS CSC, AXI Traffic Generator and an independent-clock AXI4-Stream Data FIFO. RTL handles RAW12 or RAW10 crop, sensor-specific metadata, YUYV packing, fault markers and the I420 writer. |
| OV5640_PMOD | Parallel DVP recovery, 2× line replay, an independent-clock AXI4-Stream Data FIFO and a third I420 writer. The sensor supplies UYVY, so no Bayer IP is required here. |
| Sensor_Control | Three camera VIOs, a shared release VIO and Processor System Reset. The I/O module provides the physical open-drain sensor controls and PMOD clock. |
| LPDDR5_Store | SmartConnect arbitrates three write ports, the read port and MicroBlaze V's two memory interfaces. The LPDDR5 controller connects directly to the board preset. |
| I420_Playout | Slot allocation, end-of-frame fencing, an AXI DataMover read channel, a packet-mode row FIFO, a row controller and VIO status. The reader releases each token when transport completes or the failed transfer drains. |
| J17_and_DMA | J17_Packet_Memory uses a dual-clock Block Memory Generator. J17_PCR1_DMA handles GMII receive, frame checks, record commits, host ring, source tagging and camera-to-host DMA. The PCIe readback fence checks that writes reached the host before publishing progress. |
| USB4_PCIe | PCIe4CE hard endpoint configured for up to Gen3 ×4, reference buffer and function-level reset handling. Link negotiation and driver compatibility need a board test. |
| Control_MicroBlaze_V | MicroBlaze V, local memory, debug, interrupt controller, timer, UARTs, GPIO, IIC and platform bridge. The processor is available for control experiments. Camera startup currently uses VIO and fixed register writes. |
| Clocks_and_Resets | Clocking Wizard makes 100 MHz video and 200 MHz D-PHY clocks. PCIe supplies the 125 MHz storage clock. Processor System Reset handles each domain. |

Each MIPI path processes two pixels per cycle. Double-click J31_ISP_Init or J26_ISP_Init to inspect AXI Traffic Generator settings. Each uses two AXI4-Lite channels to program the Bayer and color IPs, check the registers and start processing. The generated memory files come from [isp_program.tcl](isp_program.tcl). A failed check prevents capture. Sensor programming over I²C is separate.

The three crossing FIFOs hold 64 words each. Marker handling stays in the adapters so a camera that cannot pause on a full FIFO can discard a damaged frame and resume at the next start of frame. Each writer handles chroma averaging, row stride, rejected frames and double-buffer ownership. A replacement must preserve those behaviors.

## Memory map

The camera clients use the S0 aperture from 0x80000000 through 0xBFFFFFFF. They exclude S1. Each camera has two 4 MiB slots with Y pitch 2048 and U/V pitch 1024. The reader removes line padding while retaining the eight extra image rows.

| Host ID | Sensor | First slot | Second slot |
| --- | --- | --- | --- |
| 1 | J31 IMX477 | 0xB0000000 | 0xB0400000 |
| 2 | J26 IMX219 | 0xB0800000 | 0xB0C00000 |
| 3 | PMOD OV5640 | 0xB1000000 | 0xB1400000 |

Both MIPI profiles use 2028 pixels per line and remove 54 pixels at each edge. The two Bayer pipelines use a 12-bit data path and a BT.709 limited-range matrix. The local packet tag uses bits 121 and 120 of the first beat. J17 records have bit 127 set. See [sensor setup](control/README.md) for the tested configuration sequence with mock VIO.

## Rebuild and checks

Run `vivado -mode batch -source build.tcl` from this directory to create `project/`. MemGen needs native GCC headers and libraries. The generator checks the controller's two register headers and two ELF products. If memory generation fails, inspect the generated PHY's `MemGen.log` for missing dependencies.

For the RTL check, close the project first. From this directory use a fresh scratch directory.

```sh
board_dir="$PWD"
scratch=$(mktemp -d)
(cd "$scratch" && vivado -mode batch -source "$board_dir/tests/interfaces.tcl" -tclargs "$board_dir/project")
```

The boundary check elaborated 18 RTL instances against 44 IP interfaces, the interrupt concatenation and 167 top-level port bits. The scripts in [tests](tests/README.md) check the writer, slot manager, network and ring. The [reader test](tests/reader/README.md) uses the generated AXI DataMover and row FIFO. The [crossing test](tests/crossing/README.md) exercises one camera FIFO with asynchronous clocks. The [ISP test](tests/isp/README.md) exercises the crop and setup code. The color fixture uses an 8-bit core model. Full 12-bit image fidelity needs verification.

Vivado reports limited LPDDR and preset address windows, optional AXI USER sidebands, unused outputs and VIO fanout warnings. The PMOD DVP input clock constraint is provisional. Measure the sensor clock and add board-specific input delays before timing signoff. The projects have no implemented bitstreams or measured camera rates for this revision.
