#ifndef BX71_BSP_H
#define BX71_BSP_H

#include <stdint.h>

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

#define BX71_GPIO_BASE  0x00010000u
#define BX71_UART_BASE  0x00018000u

#define GPIO ((bx71_gpio_t *)BX71_GPIO_BASE)
#define UART ((bx71_uart_t *)BX71_UART_BASE)

static inline void uart_init(uint32_t div)
{
    UART->DIV = div;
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
