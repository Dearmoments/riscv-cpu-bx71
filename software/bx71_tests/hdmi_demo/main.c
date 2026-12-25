#include "bx71_bsp.h"
#include "bx71_hdmi.h"
#include "../rv32i_selftest/tests.h"

static unsigned passes, total;

static void both(const char *s)
{
    hdmi_puts(s);
    uart_puts(s);
}

static void number(unsigned value)
{
    hdmi_putdec(value);
    uart_putdec(value);
}

/* Test MMIO, including attributes and a full-screen scroll, before drawing. */
static int test_console(void)
{
    hdmi_set_color(14, 1);
    hdmi_clear();
    if (HDMI_VRAM[0] != 0x1e20u || HDMI_VRAM[HDMI_CELLS - 1] != 0x1e20u)
        return 0;

    hdmi_put_at(0, 1, "A", 11, 0);
    hdmi_set_cursor(78, 29);
    hdmi_puts("Z\n");
    return HDMI_VRAM[0] == 0x0b41u &&
           HDMI_VRAM[28 * HDMI_COLS + 78] == 0x1e5au &&
           HDMI_VRAM[29 * HDMI_COLS + 78] == 0x1e20u &&
           HDMI_CURSOR == 29 * HDMI_COLS;
}

static void report(const char *name, int ok)
{
    ++total;
    if (ok) ++passes;
    hdmi_set_color(ok ? 10 : 12, 0);
    both(ok ? "    [PASS]  " : "    [FAIL]  ");
    hdmi_set_color(7, 0);
    both(name);
    both("\r\n");
}

int main(void)
{
    uart_init(BX71_UART_DIV);
    int text_ok = test_console();

    hdmi_set_color(15, 0);
    hdmi_clear();
    for (unsigned i = 0; i < HDMI_COLS; ++i)
        HDMI_VRAM[i] = 0x1f20u;
    hdmi_put_at(3, 0, "BX71    /    RV32I  FIVE-STAGE CPU", 15, 1);
    hdmi_put_at(57, 0, "640 x 480   80 x 30", 11, 1);
    hdmi_set_cursor(4, 3);
    hdmi_set_color(14, 0);

    /* 355 / 113 to six decimal places, with integer rounding. */
    volatile uint32_t numerator = 355000000u;
    uint32_t pi = (numerator + 56u) / 113u;
    both("Hello world, pi=");
    number(pi / 1000000u);
    both(".");
    number(pi % 1000000u);
    both("\r\n\r\n");

    hdmi_set_color(text_ok ? 10 : 12, 0);
    both(text_ok ? "    HDMI_TEXT: PASS\r\n\r\n" : "    HDMI_TEXT: FAIL\r\n\r\n");
    report("SLTIU sign-ext",  test_sltiu());
    report("ALU R/I ops",     test_alu());
    report("LUI/AUIPC",       test_lui_auipc());
    report("Branches (6)",    test_branches());
    report("JAL/JALR",        test_jal_jalr());
    report("LD/ST unaligned", test_load_store());
    report("Hazards/x0",      test_hazards());

    int cpu_ok = (passes == total && total == 7u);
    hdmi_set_color(15, cpu_ok ? 2 : 4);
    both("\r\n    RV32I_SELFTEST: ");
    both(cpu_ok ? "PASS (" : "FAIL (");
    number(passes);
    both("/");
    number(total);
    both(")\r\n");

    hdmi_put_at(4, 25, "VGA PALETTE", 8, 0);
    for (unsigned i = 0; i < 16; ++i)
        hdmi_put_at(4 + 4 * i, 26, "   ", 15, i);

    GPIO->MODE = 1u;
    GPIO->ODR = cpu_ok && text_ok && pi == 3141593u;
    // Press 'v' over the on-board serial port to inspect display memory.
    for (;;) {
        if (uart_getc_nonblock() == 'v') hdmi_dump();
    }
}
