.section .text.start,"ax",@progbits
.globl _start, park
_start:
    la sp, __stack_top
    call main
park:
    j park              # Leave the result in a0 for the debugger.
