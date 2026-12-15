# MicroBlaze V UART exercise

Trace a small bare-metal program from reset code to peripheral registers. This optional exercise builds an RV32 executable for an **imaginary memory map**. Keep it offline. The build has no board target, device image, hardware loader or camera telemetry. It is independent of the frame replay.

## Compile and inspect

Use Bash, `mktemp`, `grep` and a bare-metal RISC-V GCC toolchain with RV32IM, Zicsr, ILP32 and matching binutils. Run from the example root.

```sh
RISCV_PREFIX=riscv64-unknown-elf- bash software/build.sh
```

A full path to the toolchain prefix also works. Look for ELF32 RISC-V, entry `0x01000000`, empty data and BSS, and `UART_ELF_READY` followed by a temporary path. Open `uart.dis` and `uart.map` beside the ELF. Find the stack initialization, the load from GPIO, the UART status reads and the store to the transmit FIFO.

| Example address | Purpose |
| --- | --- |
| `0x01000000–0x01003FFF` | 16 KiB local RAM. Stack grows down from the end. |
| `0x12000000` | GPIO input register. Read the low eight bits. |
| `0x12001004` | UART Lite transmit FIFO. Write one byte with a 32-bit store. |
| `0x12001008` | UART Lite status. Bit 3 indicates a full FIFO. |

Change the fictional peripheral bases and compare disassemblies. The script requires distinct 4 KiB aligned hexadecimal addresses outside the example RAM.

```sh
GPIO_BASE=0x13000000 UART_BASE=0x13002000 bash software/build.sh
```

## Predict the output

[Startup](start.S) sets the stack pointer and calls [main](uart.c). The [linker script](bram.ld) reserves stack space and rejects nonempty data and BSS because startup omits their initialization.

For two consecutive input samples of `0xA5` and a ready UART, the program queues `GPIO=0xA5` followed by carriage return and newline. At `park`, register `a0` holds the result.

| Result | Meaning |
| ---: | --- |
| 0 | The UART accepted the line. |
| 1 | The transmit FIFO stayed full for 100,000 polls on one byte. Output may be partial. |
| 2 | No adjacent samples matched in 128 comparisons. |

The polling bounds assume the bus completes each read. Compiling the ELF verifies the build only. Hardware use would require a verified processor configuration, linker layout, peripheral map, clock and serial settings for the intended system.
