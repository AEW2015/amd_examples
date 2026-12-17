# Optional SCU200 camera startup

Use this only with the integrated SCU200 image, the matching debug probes
file and all three local sensors attached. In Vivado Hardware Manager, select
the already programmed SCU200, with its matching probes loaded and refreshed.
The startup sequence writes the sensor controls, so leave the four VIO
outputs alone while it runs. Use it before starting camera capture.

In the Tcl Console, use the path to this directory.

```tcl
source /path/to/scu200/control/start.tcl
scu200_camera::start
```

Sourcing the file defines commands. The second line checks the selected
device and four VIOs under `Sensor_Control`. It assumes the fresh image's
initial control state. The one-bit `mipi_bank_control` output releases
`sensor_resets` when high. The one-bit input reports the active-high
peripheral reset. The three 8-bit camera controls use bits 4 and 5 for
open-drain SCL and SDA. The corresponding 16-bit input probes report
SCL and SDA in bits 0 and 1.

The script places J31 IMX477 and J26 IMX219 in standby, primes J26 LP-11,
releases the shared bank, then starts J26 before J31 and sets the J26 gain
code to 208. The MIPI sensors send 2028 × 1080. Each adapter drops 54 pixels
per edge before demosaicing. The parallel OV5640 sends 960 × 540 UYVY and
the FPGA doubles both dimensions. VIO bit-banging can take several minutes.
A MIPI setup error requests bank reset. An OV5640 setup error holds the
OV5640 in reset. The script leaves Hardware Manager open and performs no
FPGA programming, board power cycle, PCIe or host driver operations.

The success message covers sensor IDs, register readback and the bank reset.
Check live frames separately to verify the CSI receivers and the DMA path.

Run `tclsh mock.tcl` in this directory to test the startup script offline
with simulated I²C and SCCB pins. The mock checks the order, geometry and
gain, and rejects stale probes and a missing acknowledgement. It cannot
verify the live probes, physical bus timing or image quality.

The profiles follow the lab's previously tested camera setup. The IMX477
tables `common.regs` and `2028x1080.regs` retain the original Raspberry Pi
Linux driver attribution and GPL-2.0-only notices.
