# KU040 to SCU200 Ethernet regression

Run `python3 tests/interop.py` from the top-level project directory with Python 3 and Icarus Verilog 12 on the search path. An unpacked Icarus installation can use `IVERILOG_BASE` or `ICARUS_LIB` to specify the folder containing `ivl`, `ivlpp` and `vvp.conf`.

The KU040 mosaic test supplies the records and verifies their I420 content. Six records spanning the first header, active Y, U, V and the padded tail go through the KU040 Ethernet transmitter. The test reassembles both RGMII edges, checks all six original frames against Python CRC-32 and flips one FCS bit before the SCU200 GMII receiver. Expect five commits, one rejected packet and all 6,144 PCR1 bytes to match. The receiver writes payload words speculatively before the FCS arrives. Only a commit makes a packet visible downstream.

This is an RTL protocol check with a functional PHY bridge. It omits analog signaling, board timing, PHY management, the hardware FIFO and host DMA. Temporary captures are discarded after each run.
