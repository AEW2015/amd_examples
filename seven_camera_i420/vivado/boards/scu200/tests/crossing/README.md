# Camera clock crossing

Run the check with Vivado 2026.2, XSim, and GCC available. From this directory,
supply a new path for the scratch project.

```sh
./run.sh /tmp/camera_crossing_test
```

The test creates an isolated BD using the same `camera_crossing` procedure as
the board project. It verifies the propagated settings on the AXI4-Stream Data
FIFO before generating simulation products. The shell script runs XSim on the
generated BD and FIFO with the real adapter RTL. No FPGA is needed.

When the Vivado and XSim environments are separate, run the steps below in
their respective environments. Both need the test sources and the second
needs the project directory from the first.

```sh
vivado -mode batch -notrace -nojournal -source run.tcl -tclargs /tmp/camera_crossing_test
./run.sh --sim-only /tmp/camera_crossing_test
```

**Expected result** is a `CROSSING_PASS` line. The test sends 100 MHz camera
data to a 125 MHz reader, checks a held sensor fault and stops the read clock
to force overflow. The adapter must hold a stalled AXI beat, preserve the
ordered prefix, issue one marker per fault and wait for the next SOF. The
test resets with data queued and verifies 1,000 continuous transfers with
timestamps and frame IDs after recovery.

Each FIFO beat occupies 21 bytes. Bits 167 through 164 are padding. Bit 163
marks an abort, 162 is SOF, 161 is EOL and 160 marks valid metadata. The
remaining fields are the 32-bit YUYV word, 64-bit frame ID and 64-bit capture
timestamp, from most to least significant. Fault markers clear all payload
and metadata. This functional simulation does not check physical CDC timing.
