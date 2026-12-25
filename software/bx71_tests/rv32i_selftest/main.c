#include "bx71_bsp.h"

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

/* 1. SLTIU sign-extension regression test (RV32I spec: imm12 sign-extends before unsigned compare) */
static int test_sltiu(void)
{
    volatile uint32_t v;
    uint32_t r;

    v = 0x00001000u;
    asm volatile("sltiu %0, %1, -1" : "=r"(r) : "r"(v));
    if (r != 1u) return 0; /* Unfixed core zero-extended -1 to 0xFFF and returned 0! */

    v = 0xFFFFFFFFu;
    asm volatile("sltiu %0, %1, -1" : "=r"(r) : "r"(v));
    if (r != 0u) return 0;

    v = 0xFFFFF7FFu;
    asm volatile("sltiu %0, %1, -2048" : "=r"(r) : "r"(v));
    if (r != 1u) return 0;

    v = 0xFFFFF800u;
    asm volatile("sltiu %0, %1, -2048" : "=r"(r) : "r"(v));
    if (r != 0u) return 0;

    v = 0u;
    asm volatile("sltiu %0, %1, 1" : "=r"(r) : "r"(v));
    if (r != 1u) return 0;

    v = 1u;
    asm volatile("sltiu %0, %1, 1" : "=r"(r) : "r"(v));
    if (r != 0u) return 0;

    return 1;
}

/* 2. ALU R-type and I-type instructions */
static int test_alu(void)
{
    volatile uint32_t a = 0x80000004u;
    volatile uint32_t b = 0x00000005u;
    volatile uint32_t c = 0x12345678u;
    uint32_t r;

    asm volatile("add %0, %1, %2" : "=r"(r) : "r"(a), "r"(b));
    if (r != 0x80000009u) return 0;
    asm volatile("sub %0, %1, %2" : "=r"(r) : "r"(b), "r"(a));
    if (r != 0x80000001u) return 0;
    asm volatile("sll %0, %1, %2" : "=r"(r) : "r"(b), "r"(b));
    if (r != (5u << 5)) return 0;
    asm volatile("slt %0, %1, %2" : "=r"(r) : "r"(a), "r"(b));
    if (r != 1u) return 0;
    asm volatile("sltu %0, %1, %2" : "=r"(r) : "r"(a), "r"(b));
    if (r != 0u) return 0;
    asm volatile("xor %0, %1, %2" : "=r"(r) : "r"(c), "r"(b));
    if (r != (0x12345678u ^ 5u)) return 0;
    asm volatile("srl %0, %1, %2" : "=r"(r) : "r"(a), "r"(b));
    if (r != (0x80000004u >> 5)) return 0;
    asm volatile("sra %0, %1, %2" : "=r"(r) : "r"(a), "r"(b));
    if (r != 0xFC000000u) return 0;
    asm volatile("or %0, %1, %2" : "=r"(r) : "r"(c), "r"(b));
    if (r != (0x12345678u | 5u)) return 0;
    asm volatile("and %0, %1, %2" : "=r"(r) : "r"(c), "r"(b));
    if (r != 0u) return 0;

    /* I-type */
    asm volatile("addi %0, %1, -5" : "=r"(r) : "r"(b));
    if (r != 0u) return 0;
    asm volatile("slti %0, %1, 0" : "=r"(r) : "r"(a));
    if (r != 1u) return 0;
    asm volatile("slti %0, %1, -1" : "=r"(r) : "r"(b));
    if (r != 0u) return 0;
    asm volatile("xori %0, %1, -1" : "=r"(r) : "r"(c));
    if (r != ~0x12345678u) return 0;
    asm volatile("ori %0, %1, 0x055" : "=r"(r) : "r"(c));
    if (r != (0x12345678u | 0x055u)) return 0;
    asm volatile("andi %0, %1, 0x0FF" : "=r"(r) : "r"(c));
    if (r != 0x78u) return 0;
    asm volatile("slli %0, %1, 4" : "=r"(r) : "r"(b));
    if (r != 0x50u) return 0;
    asm volatile("srli %0, %1, 4" : "=r"(r) : "r"(a));
    if (r != 0x08000000u) return 0;
    asm volatile("srai %0, %1, 4" : "=r"(r) : "r"(a));
    if (r != 0xF8000000u) return 0;

    return 1;
}

/* 3. LUI & AUIPC */
static int test_lui_auipc(void)
{
    uint32_t u, p1, p2;
    asm volatile("lui %0, 0x12345" : "=r"(u));
    if (u != 0x12345000u) return 0;

    asm volatile(
        "auipc %0, 0\n"
        "auipc %1, 0x10\n"
        : "=r"(p1), "=r"(p2)
    );
    if ((p2 - p1) != 0x00010004u) return 0;

    return 1;
}

/* 4. All 6 branch instructions */
#define TEST_BR(insn, a, b, expect) do { \
    volatile uint32_t va = (a), vb = (b); \
    uint32_t taken; \
    asm volatile( \
        "li %0, 1\n" \
        insn " %1, %2, 1f\n" \
        "li %0, 0\n" \
        "1:\n" \
        : "=&r"(taken) \
        : "r"(va), "r"(vb) \
    ); \
    if (taken != (uint32_t)(expect)) return 0; \
} while (0)

static int test_branches(void)
{
    TEST_BR("beq",  0x12345678u, 0x12345678u, 1);
    TEST_BR("beq",  0x12345678u, 0x12345679u, 0);
    TEST_BR("bne",  0x12345678u, 0x12345679u, 1);
    TEST_BR("bne",  0x12345678u, 0x12345678u, 0);

    TEST_BR("blt",  0xFFFFFFFFu, 0x00000000u, 1);
    TEST_BR("blt",  0x80000000u, 0x7FFFFFFFu, 1);
    TEST_BR("blt",  0x00000005u, 0x00000005u, 0);
    TEST_BR("bge",  0xFFFFFFFFu, 0x00000000u, 0);
    TEST_BR("bge",  0x7FFFFFFFu, 0x80000000u, 1);
    TEST_BR("bge",  0x00000005u, 0x00000005u, 1);

    TEST_BR("bltu", 0xFFFFFFFFu, 0x00000000u, 0);
    TEST_BR("bltu", 0x00000001u, 0xFFFFFFFFu, 1);
    TEST_BR("bltu", 0x80000000u, 0x80000000u, 0);
    TEST_BR("bgeu", 0xFFFFFFFFu, 0x00000001u, 1);
    TEST_BR("bgeu", 0x7FFFFFFFu, 0x80000000u, 0);
    TEST_BR("bgeu", 0x80000000u, 0x80000000u, 1);

    return 1;
}

/* 5. JAL & JALR (including bit 0 masking on JALR target) */
static int test_jal_jalr(void)
{
    uint32_t ok = 0u;
    uint32_t link = 0u;
    uint32_t after = 0u;
    asm volatile(
        "jal %0, 1f\n"
        "j 2f\n"
        "1:\n"
        "auipc %1, 0\n"
        "addi %1, %1, -4\n"
        "li %2, 1\n"
        "2:\n"
        : "=&r"(link), "=&r"(after), "+r"(ok)
    );
    if (ok != 1u || link != after) return 0;

    /* JALR with LSB=1 in target address must clear bit 0 */
    ok = 0u;
    asm volatile(
        "la t0, 3f\n"
        "ori t0, t0, 1\n"
        "jalr %0, t0, 0\n"
        "j 4f\n"
        "3:\n"
        "li %1, 1\n"
        "4:\n"
        : "=&r"(link), "+r"(ok)
        :
        : "t0"
    );
    if (ok != 1u) return 0;

    return 1;
}

/* 6. Load/Store byte/half/word, sign-extension, and unaligned accesses */
static int test_load_store(void)
{
    volatile uint8_t buf[16] __attribute__((aligned(4)));
    for (int i = 0; i < 16; i++) buf[i] = 0u;

    /* Aligned SW / LW */
    volatile uint32_t *wp = (volatile uint32_t *)&buf[0];
    *wp = 0xDEADBEEFu;
    if (*wp != 0xDEADBEEFu) return 0;

    /* SB / LB / LBU across offsets 0..3 */
    buf[4] = 0x80u;
    buf[5] = 0x7Fu;
    buf[6] = 0xFFu;
    buf[7] = 0x01u;
    if ((int32_t)(volatile int8_t)buf[4] != -128) return 0;
    if ((uint32_t)buf[4] != 0x80u) return 0;
    if ((int32_t)(volatile int8_t)buf[5] != 127) return 0;
    if ((int32_t)(volatile int8_t)buf[6] != -1) return 0;
    if ((uint32_t)buf[6] != 0xFFu) return 0;
    if ((int32_t)(volatile int8_t)buf[7] != 1) return 0;

    /* Explicit asm LB/LBU/LH/LHU sign-extension */
    uint32_t v;
    asm volatile("lb %0, 4(%1)" : "=r"(v) : "r"(buf));
    if (v != 0xFFFFFF80u) return 0;
    asm volatile("lbu %0, 4(%1)" : "=r"(v) : "r"(buf));
    if (v != 0x00000080u) return 0;

    /* SH / LH / LHU at aligned offsets 0, 2 */
    volatile uint16_t *hp0 = (volatile uint16_t *)&buf[8];
    volatile uint16_t *hp2 = (volatile uint16_t *)&buf[10];
    *hp0 = 0x8001u;
    *hp2 = 0x7FFEu;
    asm volatile("lh %0, 8(%1)" : "=r"(v) : "r"(buf));
    if (v != 0xFFFF8001u) return 0;
    asm volatile("lhu %0, 8(%1)" : "=r"(v) : "r"(buf));
    if (v != 0x00008001u) return 0;
    asm volatile("lh %0, 10(%1)" : "=r"(v) : "r"(buf));
    if (v != 0x00007FFEu) return 0;

    /* Unaligned SW / LW across word boundaries (+1, +2, +3) */
    uint32_t pat = 0x11223344u;
    for (int off = 1; off <= 3; off++) {
        uint32_t addr = (uint32_t)(&buf[off]);
        asm volatile("sw %0, 0(%1)" : : "r"(pat), "r"(addr) : "memory");
        asm volatile("lw %0, 0(%1)" : "=r"(v) : "r"(addr) : "memory");
        if (v != pat) return 0;
        pat += 0x01010101u;
    }

    /* Unaligned SH / LH / LHU at +3 crossing boundary */
    uint32_t haddr = (uint32_t)(&buf[3]);
    asm volatile("sh %0, 0(%1)" : : "r"(0x89ABu), "r"(haddr) : "memory");
    asm volatile("lh %0, 0(%1)" : "=r"(v) : "r"(haddr) : "memory");
    if (v != 0xFFFF89ABu) return 0;
    asm volatile("lhu %0, 0(%1)" : "=r"(v) : "r"(haddr) : "memory");
    if (v != 0x000089ABu) return 0;

    return 1;
}

/* 7. Pipeline forwarding, load-use (ALU & branch), and x0 immutability */
static int test_hazards(void)
{
    volatile uint32_t mem[2] = { 0x0000002Au, 0x00000055u };
    uint32_t r;

    /* Back-to-back EX->EX dependency chain */
    asm volatile(
        "li t0, 10\n"
        "addi t1, t0, 5\n"
        "add  t2, t1, t0\n"
        "sub  t3, t2, t1\n"
        "xor  %0, t3, t2\n"
        : "=r"(r)
        :
        : "t0", "t1", "t2", "t3"
    );
    if (r != (0xAu ^ 0x19u)) return 0;

    /* MW->EX forwarding */
    asm volatile(
        "li t0, 7\n"
        "nop\n"
        "addi %0, t0, 3\n"
        : "=r"(r)
        :
        : "t0"
    );
    if (r != 10u) return 0;

    /* Load-Use -> ALU */
    asm volatile(
        "lw   t0, 0(%1)\n"
        "addi %0, t0, 8\n"
        : "=r"(r)
        : "r"(mem)
        : "t0"
    );
    if (r != 0x32u) return 0;

    /* Load-Use -> Branch */
    asm volatile(
        "li   t1, 0x55\n"
        "li   %0, 0\n"
        "lw   t0, 4(%1)\n"
        "bne  t0, t1, 1f\n"
        "li   %0, 1\n"
        "1:\n"
        : "=&r"(r)
        : "r"(mem)
        : "t0", "t1"
    );
    if (r != 1u) return 0;

    /* x0 immutability */
    asm volatile(
        "addi x0, x0, 123\n"
        "lui  x0, 0xABCDE\n"
        "add  %0, x0, x0\n"
        : "=r"(r)
    );
    if (r != 0u) return 0;

    return 1;
}

int main(void)
{
    pass_cnt = 0u;
    fail_cnt = 0u;

    GPIO->MODE = 0x0000000Fu;
    GPIO->ODR  = 0x00000000u;
    uart_init(21u);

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
