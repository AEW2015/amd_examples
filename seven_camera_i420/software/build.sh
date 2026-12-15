#!/usr/bin/env bash
# Produce an unprogrammed RV32 ELF in a temporary directory.
set -euo pipefail
export LC_ALL=C

src=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
prefix=${prefix%-}
for tool in gcc readelf objdump size; do
    command -v "$prefix-$tool" >/dev/null || {
        echo "Missing $prefix-$tool. Set RISCV_PREFIX to your bare-metal tool prefix." >&2
        exit 2
    }
done

# Fictional, page-aligned peripheral windows. Each peripheral owns one page.
uart=${UART_BASE:-0x12001000}
gpio=${GPIO_BASE:-0x12000000}
for addr in "$uart" "$gpio"; do
    if [[ ! "$addr" =~ ^0[xX][[:xdigit:]]{1,8}$ ]] ||
       (( addr % 4096 || (addr >= 0x01000000 && addr < 0x01004000) )); then
        echo "Use a 4 KiB aligned RV32 hexadecimal address outside the example RAM." >&2
        exit 2
    fi
done
if (( uart == gpio )); then
    echo "UART and GPIO need distinct addresses." >&2
    exit 2
fi
echo "Offline build. UART_BASE=$uart GPIO_BASE=$gpio"

out=$(mktemp -d "${TMPDIR:-/tmp}/uart-lab.XXXXXX")
elf="$out/uart.elf"
"$prefix-gcc" -march=rv32im_zicsr -mabi=ilp32 -Os -Wall -Wextra -Werror \
    -ffreestanding -fno-pic -fno-pie -msmall-data-limit=0 -nostdlib -nostartfiles \
    -DUART_BASE="$uart" -DGPIO_BASE="$gpio" -T "$src/bram.ld" \
    -Wl,--build-id=none,--no-relax,-Map,"$out/uart.map" \
    "$src/start.S" "$src/uart.c" -o "$elf"
"$prefix-readelf" -h "$elf" | grep -E 'Class:|Machine:|Entry point'
"$prefix-size" "$elf"
"$prefix-objdump" -d "$elf" > "$out/uart.dis"
echo "UART_ELF_READY $elf"
