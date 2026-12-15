OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY
{
    /* Synthetic 16 KiB RAM region for offline study. */
    bram (rwx) : ORIGIN = 0x01000000, LENGTH = 16K
}
SECTIONS
{
    .text : { KEEP(*(.text.start)) *(.text .text.*) } > bram
    .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > bram
    .data : { *(.data .data.* .sdata .sdata.*) } > bram
    .bss (NOLOAD) : { *(.bss .bss.* .sbss .sbss.*) *(COMMON) } > bram
    __stack_top = ORIGIN(bram) + LENGTH(bram);
    ASSERT(_start == ORIGIN(bram), "Unexpected entry point")
    ASSERT(. <= __stack_top - 1024, "Reserve 1 KiB for the stack")
    ASSERT(SIZEOF(.data) == 0 && SIZEOF(.bss) == 0, "Startup omits data/BSS initialization")
}
