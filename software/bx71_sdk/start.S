.section .text.start
.globl _start
_start:
    /* Set stack pointer to top of 128 KB BRAM */
    la   sp, __stack_top

    /* Clear .bss: [__bss_start, __bss_end) */
    la   t0, __bss_start
    la   t1, __bss_end
1:
    bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:
    call main

_halt:
    j    _halt
