# VPSS RGB to 4:2:0 pixel test

From the project root, generate the Vivado IP products first. Source the Vitis 2026.2 environment, make Icarus Verilog 12 and Tcl available and run this command.

```sh
bash tests/csc/run.sh
```

An optional positional argument points to a different generated project directory. The script generates the 12-bit CSC simulation model with Vitis HLS from the VPSS output products. All generated files stay in a fresh scratch directory. The script prints that path. To reuse an existing 12-bit model, pass `--rtl /path/to/csc/sol/syn/verilog`.

The test replays the 36 BT.709 register values from [video.tcl](../../control/video.tcl), sets the test height to eight lines and enables auto-restart for six frames. Each line is 2,028 pixels wide. The patterns are red, green, blue, black, white and alternating black and white. The checker verifies both 12-bit luma samples, Cb and Cr on even rows, zero chroma lanes on odd rows, the upper eight bits that feed the I420 conversion, start-of-frame and end-of-line markers and stability under backpressure.

A successful run reports `CSC420_PASS`, 48,672 pixel pairs and 8,852 stalled cycles with the generated 2026.2 reference model. This test exercises the CSC between RGB input and 4:2:0 stream output in isolation. The testbench is excluded from the FPGA design.
