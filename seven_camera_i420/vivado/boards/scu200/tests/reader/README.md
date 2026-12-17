# Read a packed frame from pitched LPDDR5 rows

From the SCU200 source directory in a Vivado 2026.2 environment, run the test in a new folder.

```sh
board_dir="$PWD"
scratch=$(mktemp -d)
(cd "$scratch" && vivado -mode batch -source "$board_dir/tests/reader/run.tcl")
```

The script uses [the board configuration](../../reader_config.tcl) to create the AXI DataMover and the packet-mode AXI4-Stream Data FIFO. XSim runs both generated cores with [the row controller](../../rtl/scu200_raw_preview_reader.v). The memory and host are test models.

Read the [command fields](https://docs.amd.com/r/en-US/pg022_axi_datamover/Command-Interface) and [completion status](https://docs.amd.com/r/en-US/pg022_axi_datamover/Status-Interface) in AMD PG022 alongside `cmd_data` and `status_data`. The controller issues one aligned command per row. The 128-beat FIFO can hold the longest row of 60 beats while the controller checks completion. Each 32-byte beat carries packed pixels. The controller advances by the stored pitch.

| Plane | Rows | Packed bytes per row | Stored stride |
| --- | ---: | ---: | ---: |
| Y | 1,088 | 1,920 | 2,048 |
| U | 544 | 960 | 1,024 |
| V | 544 | 960 | 1,024 |

Look for these four results.

* `HOST_ABORT_PASS` confirms that a host transport reset during a read drains the in-flight command without forwarding its data.
* `SLVERR_PASS` confirms that a failed memory read suppresses the first row and returns the slot.
* `I420_PASS` checks 2,176 commands, matching status counts, stalls and all 3,133,440 bytes on the next frame. It also checks that the slot remains busy until the transport acknowledges completion.
* `SCU200_READER_TEST_PASS` confirms that the test reached its final assertion.

The simulation does not measure the physical LPDDR5 or PCIe throughput. Run the separate [transport tests](../README.md) for packet contents and DMA ring recovery.
