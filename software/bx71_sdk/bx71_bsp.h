#ifndef BX71_BSP_H
#define BX71_BSP_H

#include <stdint.h>

#ifndef BX71_CPU_HZ
#define BX71_CPU_HZ 50000000u
#endif
#ifdef BX71_SIM
#define BX71_UART_DIV 1u
#else
#define BX71_UART_DIV ((BX71_CPU_HZ + 57600u) / 115200u - 1u)
#endif

typedef struct {
    volatile uint32_t ODR;
    volatile uint32_t IDR;
    volatile uint32_t MODE;
} bx71_gpio_t;

typedef struct {
    volatile uint32_t DIV;
    volatile uint32_t SR;
    volatile uint32_t DR;
    volatile uint32_t COUNT;
} bx71_uart_t;

#define BX71_GPIO_BASE  0x00030000u
#define BX71_UART_BASE  0x00038000u

#define GPIO ((bx71_gpio_t *)BX71_GPIO_BASE)
#define UART ((bx71_uart_t *)BX71_UART_BASE)

static inline void uart_init(uint32_t div)
{
    UART->DIV = div;
}

static inline int uart_getc_nonblock(void)
{
    uint32_t v = UART->DR;
    return (v & 0x80000000u) ? (int)(v & 0xffu) : -1;
}

static inline void uart_putc(char c)
{
    while ((UART->SR & 0x1u) == 0u) {
    }
    UART->DR = (uint8_t)c;
}

static inline void uart_puts(const char *s)
{
    while (*s) {
        uart_putc(*s++);
    }
}

static inline void uart_puthex(uint32_t v)
{
    static const char hex[] = "0123456789ABCDEF";
    uart_puts("0x");
    for (int i = 28; i >= 0; i -= 4) {
        uart_putc(hex[(v >> i) & 0xFu]);
    }
}

static inline void uart_putdec(uint32_t v)
{
    char buf[12];
    int n = 0;
    if (v == 0u) {
        uart_putc('0');
        return;
    }
    while (v > 0u) {
        buf[n++] = (char)('0' + (v % 10u));
        v /= 10u;
    }
    while (n > 0) {
        uart_putc(buf[--n]);
    }
}

#endif /* BX71_BSP_H */
