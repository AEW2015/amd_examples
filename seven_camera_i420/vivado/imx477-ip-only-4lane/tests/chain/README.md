# RAW12 to I420 chain in XSim

In a Vivado and Vitis 2026.2 shell with GCC and Tcl, generate the project output products first. From this directory run `bash run.sh` or `bash run.sh /path/to/project`. The runner compares the CSC program against the control script, generates Bayer and CSC models, runs the native writer test and then uses its generated IP for the connected simulation. It prints a scratch directory. All HDL in this test stays outside the board project.

To reuse existing models, open a fresh scratch folder and run `bash /path/to/chain.sh /path/to/bayer/sol/syn/verilog /path/to/csc/sol/syn/verilog /path/to/writer-sim/writer_sim.gen/sources_1/ip/imx477_writer`. Use the module prefixes from the supplied HLS scripts.

A synthetic 2028 × 32 RGGB test image feeds two RAW12 pixels per cycle. The height and last row override the 1080-row register values for this shortened simulation. The generated Bayer and VPSS outputs must each have exactly 32,448 accepted pairs with correct start-of-frame and end-of-line markers. AXI memory stalls exercise the writer. Require `CHAIN_PASS` and `PLANAR_WRITER_PASS`. The test compares 43,008 active Y, U and V bytes inside four stripes against limited-range BT.709 values with tolerance ±2. It excludes filter boundaries. It does not exercise the CSI-2 receiver, physical memory, sensor or JTAG.
