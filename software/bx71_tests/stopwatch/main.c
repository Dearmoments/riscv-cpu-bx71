#include "bx71_bsp.h"
#include "bx71_hdmi.h"

#define CLINT_WORDS    ((volatile uint32_t *)0x00024000u)
#define MTIME_LO       CLINT_WORDS[0]
#define MTIME_HI       CLINT_WORDS[1]
#define MTIMECMP_LO    CLINT_WORDS[2]
#define MTIMECMP_HI    CLINT_WORDS[3]
#define ACCEPT_CYCLES  CLINT_WORDS[4]
#define TIMER_CAUSE    0x80000007u
#ifdef BX71_SIM
#define PERIOD 32000u
#else
#define PERIOD BX71_CPU_HZ
#endif

static volatile uint32_t ticks, accept_cycles, handler_cycles;
static volatile uint32_t sync_cause, sync_pc, sync_count;
static volatile uint64_t deadline;

static uint64_t read_time(void)
{
    uint32_t hi, lo;
    do {
        hi = MTIME_HI;
        lo = MTIME_LO;
    } while (MTIME_HI != hi);
    return ((uint64_t)hi << 32) | lo;
}

static inline void set_alarm(uint64_t when)
{
    /* On RV32 defer the low half until the high half is valid. */
    MTIMECMP_LO = UINT32_MAX;
    MTIMECMP_HI = (uint32_t)(when >> 32);
    MTIMECMP_LO = (uint32_t)when;
}

static void __attribute__((interrupt("machine"), aligned(4))) trap_entry(void)
{
    uint32_t cause, pc, sample;
    /* Both cycle and mtime start on cpu_rst_n release. This sample includes
       the redirect and GCC interrupt prologue; it is distinct from EX accept. */
    asm volatile("csrr %0, 0xc00" : "=r"(sample));
    asm volatile("csrr %0, mcause" : "=r"(cause));
    if (cause == TIMER_CAUSE) {
        /* Measure request -> core accepting the interrupt, not UART time. */
        accept_cycles = ACCEPT_CYCLES;
        handler_cycles = sample - (uint32_t)deadline;
        uint64_t next = deadline + PERIOD;
        deadline = next;
        set_alarm(next);
        ++ticks;
    } else if (cause == 11u || cause == 3u) {
        asm volatile("csrr %0, mepc" : "=r"(pc));
        sync_cause = cause;
        sync_pc = pc;
        ++sync_count;
        /* ECALL and EBREAK are both 4 bytes on this RV32I core. */
        asm volatile("csrw mepc, %0" :: "r"(pc + 4u) : "memory");
    } else {
        uart_puts("UNEXPECTED_TRAP ");
        uart_puthex(cause);
        uart_puts("\r\n");
        for (;;) {}
    }
}

static int test_traps(void)
{
    uint32_t expected;
    asm volatile("la %0, 1f\n1: ecall" : "=r"(expected) :: "memory");
    if (sync_pc != expected || sync_cause != 11u || sync_count != 1u)
        return 0;
    asm volatile("la %0, 1f\n1: ebreak" : "=r"(expected) :: "memory");
    return sync_pc == expected && sync_cause == 3u && sync_count == 2u;
}

/* Keep arithmetic, memory and control flow live across asynchronous traps.
 * Check both the running sum and its stored copy after every 256 iterations. */
static int work_block(void)
{
    uint32_t i, sum, stored;
    volatile uint32_t scratch;
    asm volatile(
        "li %0, 256\n"
        "li %1, 0\n"
        "1: add %1, %1, %0\n"
        "sw %1, 0(%3)\n"
        "lw %2, 0(%3)\n"
        "addi %0, %0, -1\n"
        "bnez %0, 1b\n"
        : "=&r"(i), "=&r"(sum), "=&r"(stored)
        : "r"(&scratch) : "memory");
    return sum == 32896u && stored == sum && i == 0;
}

static void two_digits(char *dest, uint32_t value)
{
    dest[0] = (char)('0' + value / 10u);
    dest[1] = (char)('0' + value % 10u);
}

static void show_tick(uint32_t seconds, uint32_t latency, uint32_t handler, uint32_t blocks)
{
    char stamp[] = "00:00:00";
    two_digits(stamp, (seconds / 3600u) % 100u);
    two_digits(stamp + 3, (seconds / 60u) % 60u);
    two_digits(stamp + 6, seconds % 60u);
    hdmi_put_at(70, 0, stamp, 14, 1);
    hdmi_set_cursor(4, 7);
    hdmi_puts("Timer request to trap acceptance (cycles)    ");
    hdmi_putdec(latency);
    hdmi_puts("          ");
    hdmi_set_cursor(4, 8);
    hdmi_puts("Timer request to C handler (cycles)          ");
    hdmi_putdec(handler);
    hdmi_puts("          ");
    hdmi_set_cursor(4, 9);
    hdmi_puts("Verified work blocks (256 iterations each)   ");
    hdmi_putdec(blocks);
    hdmi_puts("          ");

    uart_puts(stamp);
    uart_puts(" timer_accept_cycles=");
    uart_putdec(latency);
    uart_puts(" handler_cycles=");
    uart_putdec(handler);
    uart_puts(" work=");
    uart_putdec(blocks);
    uart_puts("\r\n");
}

int main(void)
{
    uart_init(BX71_UART_DIV);
    hdmi_set_color(15, 0);
    hdmi_clear();
    for (unsigned i = 0; i < HDMI_COLS; ++i)
        HDMI_VRAM[i] = 0x1f20u;
    hdmi_put_at(3, 0, "BX71    /    M-MODE INTERRUPTS", 15, 1);
    hdmi_put_at(70, 0, "00:00:00", 14, 1);

    asm volatile("csrci mstatus, 8\ncsrw mtvec, %0" :: "r"(trap_entry) : "memory");
    if (!test_traps()) {
        uart_puts("TRAP_SELFTEST: FAIL\r\n");
        hdmi_put_at(4, 4, "TRAP_SELFTEST: FAIL", 12, 0);
        for (;;) {}
    }
    uart_puts("TRAP_SELFTEST: PASS\r\n");
    hdmi_put_at(4, 4, "ECALL  /  EBREAK  /  MRET      PASS", 10, 0);
    hdmi_set_color(11, 0);

    uint32_t shown = 0, blocks = 0;
    deadline = read_time() + PERIOD;
    set_alarm(deadline);
    asm volatile("csrw mie, %0\ncsrsi mstatus, 8" :: "r"(1u << 7) : "memory");

    for (;;) {
        if (!work_block()) {
            uart_puts("WORK_SELFTEST: FAIL\r\n");
            hdmi_put_at(4, 11, "WORK_SELFTEST: FAIL", 12, 0);
            for (;;) {}
        }
        ++blocks;
        uint32_t now = ticks;
        if (now != shown) {
            uint32_t latency = accept_cycles, handler = handler_cycles;
            if (now != ticks) continue;
            show_tick(now, latency, handler, blocks);
            shown = now;
        }
    }
}
