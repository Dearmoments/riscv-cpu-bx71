#include "bx71_bsp.h"
#include "tests.h"

static uint32_t pass_cnt;
static uint32_t fail_cnt;

static void report(const char *name, int ok)
{
    uart_puts(ok ? "[PASS] " : "[FAIL] ");
    uart_puts(name);
    uart_puts("\r\n");
    if (ok) {
        pass_cnt++;
    } else {
        fail_cnt++;
    }
}

int main(void)
{
    pass_cnt = 0u;
    fail_cnt = 0u;

    GPIO->MODE = 0x0000000Fu;
    GPIO->ODR  = 0x00000000u;
    uart_init(BX71_UART_DIV);

    uart_puts("=== BX71 RV32I SELFTEST ===\r\n");
    report("SLTIU sign-ext",  test_sltiu());
    report("ALU R/I ops",     test_alu());
    report("LUI/AUIPC",       test_lui_auipc());
    report("Branches (6)",    test_branches());
    report("JAL/JALR",        test_jal_jalr());
    report("LD/ST unaligned", test_load_store());
    report("Hazards/x0",      test_hazards());

    uart_puts("RV32I_SELFTEST: ");
    uart_puts((fail_cnt == 0u) ? "PASS (" : "FAIL (");
    uart_putdec(pass_cnt);
    uart_putc('/');
    uart_putdec(pass_cnt + fail_cnt);
    uart_puts(")\r\n");

    GPIO->ODR = (fail_cnt == 0u) ? 0x0000000Au : 0x00000005u;
    for (;;) {
    }
}
