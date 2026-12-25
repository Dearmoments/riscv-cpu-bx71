#ifndef BX71_HDMI_H
#define BX71_HDMI_H

#include <stdint.h>
#include "bx71_bsp.h"

/*
 * Coordinates are zero based. Colours use the 16-entry VGA palette.
 * The text console owns the cursor and current attribute. Serialize whole
 * strings (and clears) with a mutex if more than one task uses the console.
 */
#define HDMI_COLS       80u
#define HDMI_ROWS       30u
#define HDMI_CELLS      (HDMI_COLS * HDMI_ROWS)
#define HDMI_VRAM       ((volatile uint32_t *)0x00020000u)
#define HDMI_STATUS     HDMI_VRAM[0x3000u / 4u]
#define HDMI_CURSOR     HDMI_VRAM[0x3004u / 4u]
#define HDMI_ATTRIBUTE  HDMI_VRAM[0x3008u / 4u]
#define HDMI_CHARACTER  HDMI_VRAM[0x300cu / 4u]

static inline uint32_t hdmi_attribute(unsigned fg, unsigned bg)
{
    return (fg & 15u) | ((bg & 15u) << 4);
}

static inline void hdmi_set_color(uint8_t fg, uint8_t bg)
{
    HDMI_ATTRIBUTE = hdmi_attribute(fg, bg);
}

static inline void hdmi_set_cursor(unsigned col, unsigned row)
{
    if (col < HDMI_COLS && row < HDMI_ROWS)
        HDMI_CURSOR = row * HDMI_COLS + col;
}

static inline void hdmi_clear(void)
{
    while (HDMI_STATUS & 1u) {}
    HDMI_STATUS = 1u;
    while (HDMI_STATUS & 1u) {}
}

/* Draw one clipped line without changing the stream cursor or colours. */
static inline void hdmi_put_at(unsigned col, unsigned row, const char *s,
                               uint8_t fg, uint8_t bg)
{
    if (row >= HDMI_ROWS || col >= HDMI_COLS) return;
    unsigned pos = row * HDMI_COLS + col;
    uint32_t attr = hdmi_attribute(fg, bg) << 8;
    while (col < HDMI_COLS && *s) {
        HDMI_VRAM[pos++] = attr | (uint8_t)*s++;
        ++col;
    }
}

static inline void hdmi_scroll(void)
{
    const unsigned last = HDMI_CELLS - HDMI_COLS;
    uint32_t blank = (HDMI_ATTRIBUTE << 8) | ' ';
    for (unsigned i = 0; i < last; ++i)
        HDMI_VRAM[i] = HDMI_VRAM[i + HDMI_COLS];
    for (unsigned i = last; i < HDMI_CELLS; ++i)
        HDMI_VRAM[i] = blank;
    HDMI_CURSOR = last;
}

static inline void hdmi_putc(char c)
{
    unsigned pos = HDMI_CURSOR;
    if (c == '\r' || c == '\n') {
        pos -= pos % HDMI_COLS;
        if (c == '\n') pos += HDMI_COLS;
        if (pos < HDMI_CELLS) HDMI_CURSOR = pos;
        else hdmi_scroll();
    } else {
        HDMI_CHARACTER = (uint8_t)c;
        if (pos == HDMI_CELLS - 1) hdmi_scroll();
    }
}

static inline void hdmi_puts(const char *s)
{
    while (*s) hdmi_putc(*s++);
}

static inline void hdmi_putdec(uint32_t value)
{
    char digits[10];
    unsigned n = 0;
    do {
        digits[n++] = (char)('0' + value % 10u);
        value /= 10u;
    } while (value);
    while (n) hdmi_putc(digits[--n]);
}

static inline void hdmi_puthex(uint32_t value)
{
    static const char digits[] = "0123456789ABCDEF";
    hdmi_puts("0x");
    for (int bit = 28; bit >= 0; bit -= 4)
        hdmi_putc(digits[(value >> bit) & 15u]);
}

/* Read the text RAM back, including colours. A run is encoded as two
 * hex digits of length followed by four hex digits of the attribute/cell.
 * Keep the display lock while dumping to get a consistent snapshot. */
static inline void hdmi_dump(void)
{
    static const char digits[] = "0123456789ABCDEF";
    uart_puts("VRAM_BEGIN\r\n");
    for (unsigned row = 0; row < HDMI_ROWS; ++row) {
        for (unsigned x = 0; x < HDMI_COLS;) {
            unsigned i = row * HDMI_COLS + x;
            unsigned value = HDMI_VRAM[i], n = 1;
            while (x + n < HDMI_COLS && HDMI_VRAM[i + n] == value) ++n;
            unsigned run = (n << 16) | (value & 0xffffu);
            for (int shift = 20; shift >= 0; shift -= 4)
                uart_putc(digits[(run >> shift) & 15u]);
            x += n;
        }
        uart_puts("\r\n");
    }
    uart_puts("VRAM_END\r\n");
}

#endif
