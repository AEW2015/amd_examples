# SCU200 camera and video IP checks

## Camera adapter

Run `./run.sh` with Icarus Verilog 12 or newer on PATH. The script uses
`iverilog` and `vvp`. A relocated Icarus distribution can set `IVERILOG_BASE`
to its directory containing `ivl` and `ivlpp`.

The default test checks the two adapters in `rtl/isp/scu200_camera_isp.v`.
It drives complete 2028-pixel lines on both sensors with backpressure and
checks the 1920-pixel crop, black-level subtraction, RAW10 alignment,
metadata, YUYV byte order and error handling. It supplies delayed video
markers and checks that an AXI Traffic Generator success mid-frame only
enables the next frame and a failed readback prevents capture.

## AXI Traffic Generator

After building the project and generating simulation products, run the
following command with Vivado 2026.2, XSim and GCC on PATH.

```sh
./simulate_isp.sh /path/to/scu200_catalog_project
```

The script checks that J31 and J26 have identical address, data, mask and
control ROMs. XSim runs the J31 generator and adapter with stalled AXI4-Lite
slaves. The 54 commands in `isp_program.tcl` perform 41 writes and 13 reads.
Channel 1 programs Video Demosaic at 0x0000. Channel 2 programs the VPSS
color converter at 0x10000. A bad width readback must block both starts.
After reset both cores must start again, with auto-restart enabled.

To use Vivado-generated HLS register slaves in place of the test registers,
pass the two generated Verilog files as additional arguments.

```sh
./simulate_isp.sh /path/to/scu200_catalog_project \
    /path/to/demosaic_CTRL_s_axi.v /path/to/csc_CTRL_s_axi.v
```

These checks verify register sequencing and the camera adapter's response
to the generator's `done` and `status` pins. They do not run the pixel pipelines.

## VPSS color conversion

Supply the generated VPSS CSC `hdl/verilog` directory to the Icarus script
to run the converter. This optional check also needs `tclsh`.

```sh
./run.sh /path/to/hdl/verilog
```

The directory must contain one `*_v_csc.v` and its generated dependencies.
The test expects a two-pixel-per-clock CSC with window support and horizontal
chroma resampling. It accepts the project's 12-bit core or a compatible 8-bit
fixture. The script replays the BT.709 matrix from `isp_program.tcl`, adjusts
the geometry to 128 × 32 and sends red, green, blue, black and white frames.
Input components are G, B, R from least to most significant. Each output
pair must contain Y0, Cb, Y1, Cr in that order. An 8-bit fixture scales the
offsets and clamp values to its precision.

The checks omit the physical sensor, D-PHY, demosaic pixels, memory and PCIe.
