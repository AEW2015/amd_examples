# SCU200 RTL checks

Run these tests outside the Vivado project. The models and testbenches in this directory are for simulation only. Use Python 3 and Icarus Verilog 12 or later with both `iverilog` and `vvp` on the executable search path.

```bash
python3 tests/run.py
python3 tests/run.py --full
```

Run from the `scu200` directory. The runner compiles in a temporary directory and discards the synthetic images and traces after checking the results. For an unpacked Icarus installation, set `IVERILOG_BASE` to its directory containing `ivl`, `ivlpp` and `vvp.conf`.

| Result | What the test checks |
| --- | --- |
| `WRITERS_PASS` | All three writers and the shared frame pool run together. Incoming 48 × 4 YUYV frames become six-row padded I420 frames. Each AXI sink checks address boundaries, byte strobes, Y/U/V values, rounding, padding and independent address and data stalls. The test holds both slots, injects stale tokens, rejects bad line lengths, sensor faults, timeouts and AXI errors, then verifies reuse. |
| `QUEUE_PASS` | All 64 slots of the J17 packet memory fill. The test checks rejected writes while full, nonsequential writes, one-cycle reads under stalls, 64-to-256-bit lane order and both pointer wraps over 129 committed records. |
| `FENCE_PASS` | The PCIe producer stays put when the readback data is wrong. A separate recovery request waits for a delayed readback completion. |
| `TRANSPORT_PASS` | The host model checks the DMA ring registers, requester backpressure and address sequence. It sends one valid and one corrupt Ethernet packet alongside local camera IDs 1, 2 and 3. |
| `DMA_MATCH` | An independent Python formatter checks every byte of the host records, including source tags, offsets and zero padding. |

Keep `queue_reset` active high in `rtl/network/scu200_network_datapath.sv`. A short PCIe recovery pulse must clear the Ethernet write pointer even if the receive clock has stopped. Reverting to the active-low XPM default lets pre-reset records reappear in the next ring. The recovery checks send J17 records on both sides of that reset.

The quick transport check sends 2 KiB per local camera. With `--full`, the transport receives three 3,133,440-byte synthetic frames at 1920 × 1088, crosses the ring boundary twice and checks 9,551,872 DMA bytes. The writer check uses the small geometry in both modes. The writer, queue and transport checks run separately. They omit the physical cameras, LPDDR5 controller and PCIe hard block.

By default the test substitutes a functional packet RAM, clock synchronizers, I/O buffers and a first-word fall-through FIFO. To use the Vivado 2026.2 clock crossing models, add `--xpm-cdc "$XILINX_VIVADO/data/ip/xpm/xpm_cdc/hdl/xpm_cdc.sv"`. Icarus requires the vendor assertions to be disabled. The FIFO and pads remain behavioral. Neither mode checks CDC timing or physical implementation.

## Run with the generated J17 RAM

After Vivado generates the BD output products, pass the directory containing `ip/` and `ipshared/`. Change the project path if the build directory differs.

```bash
python3 tests/run.py --full --bmg-dir project/scu200_catalog.gen/sources_1/bd/scu200_catalog
```

The queue and transport tests both use the generated wrapper and its Block Memory Generator simulation model. Port A writes 8,192 64-bit words on the GMII clock. Port B reads 2,048 256-bit words on the PCIe clock. Each wide beat puts the lowest addressed word in bits 63–0. Keep `Write_Width_B` and `Read_Width_B` at 256 in [network-memory.tcl](../network-memory.tcl). Vivado 2026.2's behavioral model uses both widths for address calculations even with the B write pins disabled. The vendor model approximates collisions. These tests prevent simultaneous ownership of a live record across ports.

For the separate sensor and color conversion checks, see the [camera adapter tests](isp/README.md).

See also the [generated AXI DataMover and row FIFO test](reader/README.md) and [camera FIFO test](crossing/README.md).
