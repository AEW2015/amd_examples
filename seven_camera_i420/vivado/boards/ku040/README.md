# KU040 four-camera I420 transmitter with catalog ISP control

[View the diagram](../ku040_catalog.svg) or [generate the two projects](../README.md#build-from-source). Open `project/ku040_catalog.xpr` in Vivado 2026.2 and select **Open Block Design**. Expand **PCam_A** through **PCam_D** in `ku040_catalog.bd` to inspect their internals. The generated wrapper is the FPGA top. The diagrams under `.gen/.../bd_0` are implementation details of the Vivado Video Processing Subsystem.

![KU040 block diagram with four PCam groups feeding a mosaic, packetizer and Ethernet transmitter](../ku040_catalog.svg)

## Data path

Each Digilent FMC PCam delivers two lanes of translated LVDS. The receiver handles the OV5647 CSI-2 tokens, per-lane delay tuning, asynchronous XPM FIFO, CRC verdict and watchdog. Vivado Video Demosaic and VPSS CSC handle two pixels per cycle at 12 bits per component. The phase is 3. The PCam input raster is 1296 × 972. One Vivado **AXI Traffic Generator** per camera configures both video blocks. It uses two independent AXI4-Lite channels and the existing camera recovery reset.

Each tile controller retains 320 × 240 pixels in two alternating slots. Eight Block Memory Generator instances hold the four cameras' Y and interleaved UV samples. The mosaic reader waits for all four cameras to publish, leases one complete slot per camera, then reads out I420 directly in Y, U and V order. It repeats each tile sample 2 × 2 and centers the resulting 640 × 480 picture in its 960 × 540 quadrant. Each frame carries 1920 × 1080 visible pixels and eight extra coded rows. If a sensor stalls after startup, the reader can repeat its last complete tile.

The packetizer divides each 3,133,440-byte mosaic into 3,109 PCR1 records. The last record carries 576 valid bytes. A packet-mode AXI4-Stream FIFO buffers eight 1 KiB records. Eth1 sends each record over 1 GbE with EtherType `0x88b7` to the SCU200 receiver. The SCU200 handles PCIe. This KU040 path uses internal block RAM and a 250 MHz differential input on H22/H23. The Clocking Wizard supplies 125 MHz. The SFP+ transmit disable is asserted on AE23.

## IP and source inventory

| Function | Vivado catalog instances | RTL references |
|---|---|---|
| One PCam, repeated four times | VIO, Bayer, VPSS, AXI Traffic Generator, Y memory, UV memory | CSI-2 receiver, tile controller |
| Shared | Clocking Wizard, FMC control VIO, packet FIFO | FMC control, mosaic reader, PCR1 packetizer, RGMII transmitter, MDIO sequencer |

The design has 27 catalog instances and 13 module references. Seven distinct module types form those references. The 12 files in [rtl](rtl/) include their five supporting modules. The AXI-stream packet FIFO replaces the earlier custom record queue. The small reset, tap and address operations stay inside the related RTL blocks.

## Automatic startup and readback

[isp_program.tcl](isp_program.tcl) generates four 64-word COE files in the project’s `init/` directory. All cameras share the same program contents. The generator operates in AXI4-Lite **System Test** mode to allow register comparisons. The first channel addresses Video Demosaic at `0x00000000` and the second addresses VPSS at `0x00010000`, each with a 64 KiB window.

1. Write the Bayer geometry and phase, the video format, the active window and both Q12 BT.709 limited-range CSC matrices.
2. Read back Bayer geometry and phase plus the VPSS geometry, video formats and active window.
3. Enable VPSS, verify auto-restart, then enable Bayer and verify auto-restart. A successful run executes 41 writes and 13 comparisons.
4. The receiver accepts frames when `done` is high and `status[1:0]` equals `01`. A failed comparison branches to the terminal ROM word. The existing per-camera watchdog restarts both video blocks and the traffic generator if no tile publishes for 200 ms. Other cameras continue operating.

The camera VIO input exposes `done` at bit 17 and `status[9:0]` at bits 16 through 7. The startup script checks this before arming each input. A successful 54-command run returned `0x0d9` in that status field during simulation.

## Rebuild and verify

From this directory, run these commands with Vivado 2026.2, XSim with its host compiler, Icarus Verilog, Python 3 and Tcl available. The generator refuses to overwrite an existing directory.

```bash
vivado -mode batch -source build.tcl -tclargs "$PWD/project_new"
python3 tests/check_project.py "$PWD/project_new"
./tests/simulate_isp.sh "$PWD/project_new"
./tests/check.sh
tclsh tests/start_mock.tcl
```

To check IP status and address assignments on an independent reopen, close the XPR and run the following from this directory.

```bash
root="$PWD"
scratch=$(mktemp -d)
(cd "$scratch" && vivado -mode batch -source "$root/tests/interfaces.tcl" -tclargs "$root/project_new")
```

For an additional RTL boundary check, run the same scratch-directory command with `tests/elaborate.tcl` in a separate empty folder. It checks the generated top and actual RTL against the 27 catalog interfaces. All 13 RTL references and 55 external port bits passed.

Vivado validated the design, generated its products and wrapper, and reopened the XPR with all 44 IP status entries up to date. This count includes the four internal VPSS cores. The project check verifies the 55 package assignments, both channels and common reset wiring for each camera, all four ROM sets, and the complete write and readback sequence. Vivado warns about individually assigned native BRAM and clock pins and SystemVerilog module-reference packaging. The catalog video IP internals require their out-of-context runs for full RTL elaboration.

XSim ran the generated AXI Traffic Generator and its actual ROMs with independently stalled AXI-Lite peripheral models. For a second test, the optional arguments to `tests/simulate_isp.sh` were two existing AMD-generated register interfaces, one for Bayer and one for an 8-bit CSC fixture. For both tests, corrupting a width readback stopped both start writes. Resetting the generator restored the full sequence. The 8-bit fixture checks register operations. The implemented camera configuration uses 12-bit components and still needs a full pixel-path test.

To run the optional test when the two generated register interface files are available, use `./tests/simulate_isp.sh PROJECT_DIR BAYER_CTRL_s_axi.v CSC_CTRL_s_axi.v`. Supply the real file paths with the original generated module names.

The included tests exercised one full tile raster and recovery, all four simulated memory responses, all 3,133,440 I420 bytes, the 3,109 PCR1 headers under backpressure and two complete RGMII frames with independently checked CRCs. The measured simulation period was 4,166,667 cycles per mosaic. This checks the output cadence with modeled inputs. New captures from each real camera at that rate, color calibration, full-IP synthesis, timing, placement, routing and board operation remain unverified.

## Sensor startup after a future bitstream build

The VIO defaults leave capture disabled. After programming this project's bitstream and matching LTX in Hardware Manager, select the KU040 and run the following from this directory in the Vivado Tcl console.

```tcl
source control/start.tcl
ku040::start [current_hw_device]
```

An optional second argument of `1` selects the sensors' color bars. The optional third argument is a Tcl dictionary of tap overrides such as `{D {48 60}}`. The starter uses the previous bench values A 504/488, B 216/216, C 228/228 and D 48/60. It powers and configures the four sensors, checks good and bad frame counters, then arms all inputs. This script was tested with mocked VIO calls. Sensor IDs, actual probe naming, lane delays and signal quality still require hardware confirmation.
