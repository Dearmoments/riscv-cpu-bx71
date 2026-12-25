/* Cortex-A9 #0, bare metal in low OCM. PS7 MIO + baud rate come from ps7_init.
 * No stack, interrupts, BSS or debugger polling. One byte per direction per
 * iteration prevents a long log line from starving keyboard input.
 */
.syntax unified
.cpu cortex-a9
.arm
.section .text
.global _start
.type _start, %function
_start:
    cpsid if
    ldr r0, =0xe0001000          /* PS UART1 */
    ldr r1, =0x43c00000          /* PL control */
    mov r2, #0x114               /* TXEN | RXEN | RSTTO */
    str r2, [r0, #0]
    dsb sy
poll:
    ldr r2, [r1, #0x04]          /* STATUS, bit 0 = cpu_run */
    tst r2, #1
    beq poll
    ldr r3, [r0, #0x2c]          /* UART_SR */
    tst r2, #2                   /* PL capture empty */
    bne keyboard
    tst r3, #0x10                /* PS TX FIFO full */
    bne keyboard
    ldr r4, [r1, #0x08]          /* PL TX pop iff valid */
    tst r4, #0x80000000
    uxtbne r4, r4
    strne r4, [r0, #0x30]
keyboard:
    tst r3, #2                   /* PS RX FIFO empty */
    bne poll
    ldr r4, [r1, #0x28]          /* PL RX queue full */
    tst r4, #1
    bne poll
    ldr r4, [r0, #0x30]
    str r4, [r1, #0x28]          /* PL UART RX push */
    dsb sy
    b poll
.size _start, .-_start
