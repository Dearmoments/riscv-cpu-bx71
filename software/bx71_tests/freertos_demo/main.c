/* Single-core BX71 / FreeRTOS demo. All peripheral accesses run on RV32I. */
#include <stdint.h>
#include <string.h>
#include "FreeRTOS.h"
#include "task.h"
#include "semphr.h"
#include "bx71_hdmi.h"

extern void freertos_risc_v_trap_handler(void);

#ifdef BX71_SIM
    enum { SAMPLES = 4, LED_TICKS = 4, SCREEN_TICKS = 12, LOG_TICKS = 20 };
#else
    enum { SAMPLES = 16, LED_TICKS = configTICK_RATE_HZ / 2,
           SCREEN_TICKS = configTICK_RATE_HZ / 4, LOG_TICKS = configTICK_RATE_HZ };
#endif

enum { LED, SHELL, SCREEN, MATH, N_TASKS };
static TaskHandle_t handles[N_TASKS];
static const char *const names[N_TASKS] = { "Heartbeat", "Shell", "HDMI", "MonteCarlo" };
static volatile uint32_t switches[N_TASKS];
static SemaphoreHandle_t io;
static volatile unsigned pulses, frames, jobs, pi_micro;
enum { OFF, ON, BLINK };
static volatile unsigned led_mode = BLINK;
static unsigned blanked, redraw = 1;
static const char *last_command = "Power on";
static unsigned sw_min = UINT32_MAX, sw_max, sw_avg;

/* Tiny freestanding runtime for the kernel's stack fill and queue copies. */
void *memset(void *p, int val, size_t n)
{
    unsigned char *dst = p;
    while (n--) *dst++ = (unsigned char)val;
    return p;
}

void *memcpy(void *dst, const void *src, size_t n)
{
    unsigned char *d = dst;
    const unsigned char *s = src;
    while (n--) *d++ = *s++;
    return dst;
}

static __attribute__((noreturn)) void panic(const char *reason, unsigned detail)
{
    portDISABLE_INTERRUPTS();
    uart_puts("\r\nFATAL ");
    uart_puts(reason);
    uart_putc(' ');
    uart_puthex(detail);
    uart_puts("\r\n");
    for (;;) {}
}
void bx71_assert(unsigned line) { panic("assert line", line); }
void vApplicationMallocFailedHook(void) { panic("heap", 0); }
void vApplicationStackOverflowHook(TaskHandle_t handle, char *name)
{
    (void)handle;
    panic("stack", (unsigned)name);
}
void freertos_risc_v_application_exception_handler(void)
{
    unsigned pc;
    __asm volatile ("csrr %0, mepc" : "=r"(pc));
    panic("exception pc", pc);
}

void bx71_switch_in(const void *tcb)
{
    static const void *previous;
    if (previous == tcb) return; /* Re-selecting the same task isn't a switch. */
    previous = tcb;
    for (unsigned i = 0; i < N_TASKS; ++i) {
        if (handles[i] == tcb) { ++switches[i]; break; }
    }
}

/*
 * Only the two priority-3 tasks are ready at this priority. Mask MTIE briefly
 * so the two timestamp reads are adjacent to the ECALL and its peer's MRET.
 * The unsigned subtraction also works across a 32-bit counter wrap.
 */
static void measure_switch(void)
{
    static volatile unsigned started, ready, stop;
    __asm volatile ("csrc mie, %0" :: "r"(128u) : "memory");
    if (!started) {
        started = 1;
        while (!ready) taskYIELD();
        unsigned total = 0;
        for (unsigned i = 0; i < SAMPLES; ++i) {
            unsigned start;
            __asm volatile ("csrr %0, 0xc00\n\tecall" : "=r"(start) :: "memory");
            unsigned elapsed = stop - start;
            configASSERT(elapsed > 0);
            if (elapsed < sw_min) sw_min = elapsed;
            if (elapsed > sw_max) sw_max = elapsed;
            total += elapsed;
        }
        sw_avg = total / SAMPLES;
        __asm volatile ("csrs mie, %0" :: "r"(128u) : "memory");
    } else {
        ready = 1;
        for (unsigned i = 0; i < SAMPLES; ++i) {
            unsigned now;
            __asm volatile ("ecall\n\tcsrr %0, 0xc00" : "=r"(now) :: "memory");
            stop = now;
        }
        taskYIELD();
    }
}

static void heartbeat(void *arg)
{
    (void)arg;
    measure_switch();
    TickType_t next = xTaskGetTickCount();
    for (;;) {
        taskENTER_CRITICAL();
        if (led_mode == BLINK) GPIO->ODR ^= 1u;
        ++pulses;
        taskEXIT_CRITICAL();
        xTaskDelayUntil(&next, LED_TICKS);
    }
}

static void compute(void *arg)
{
    (void)arg;
    /* Estimate pi from 16384 points per epoch, no floating point library. */
    uint32_t x = 0x7132ab9du;
    for (;;) {
        unsigned hits = 0;
        for (unsigned block = 0; block < 256; ++block) {
            for (unsigned i = 0; i < 64; ++i) {
                x ^= x << 13; x ^= x >> 17; x ^= x << 5;
                unsigned a = x & 0x7fffu, b = x >> 17;
                hits += (a*a + b*b < (1u << 30));
            }
            ++jobs;
        }
        pi_micro = (hits * 15625u) >> 6; /* 4 * hits * 10^6 / 16384 */
        vTaskDelay(1);
    }
}

static const char *state_name(unsigned i)
{
    switch (eTaskGetState(handles[i])) {
    case eRunning: return "running";
    case eReady:   return "ready  ";
    case eBlocked: return "blocked";
    default:       return "other  ";
    }
}

static void number(unsigned x, unsigned y, unsigned value, uint8_t fg)
{
    char field[11];
    field[10] = '\0';
    for (int j = 9; j >= 0; --j) {
        field[j] = (value || j == 9) ? (char)('0' + value % 10u) : ' ';
        value /= 10u;
    }
    hdmi_put_at(x, y, field, fg, 0);
}

static void dashboard(void)
{
    if (redraw) {
        hdmi_set_color(15, 0);
        hdmi_clear();
        hdmi_put_at(3, 1, "  BX71    /    RV32I                                   FreeRTOS " tskKERNEL_VERSION_NUMBER "  ", 0, 11);
        hdmi_put_at(4, 3, "UPTIME (s)                  TICKS                      GPIO 0", 7, 0);
        hdmi_put_at(4, 7, " TASK              STATE          SWITCH-INS         MIN FREE STACK (words) ", 15, 1);
        for (unsigned i = 0; i < N_TASKS; ++i)
            hdmi_put_at(5, 9 + 2*i, names[i], 15, 0);
        hdmi_put_at(4, 18, " MONTE CARLO    /    64 POINTS PER JOB                                      ", 15, 1);
        hdmi_put_at(5, 20, "Jobs                              Pi x 1,000,000", 7, 0);
        hdmi_put_at(5, 22, "ECALL avg cycles                  Free heap (B)", 7, 0);
        hdmi_put_at(4, 25, " SERIAL   /   ps    info    led on    led off    led auto    clear          ", 0, 11);
        hdmi_put_at(5, 27, "Last command", 7, 0);
        redraw = 0;
    }
    unsigned ticks = xTaskGetTickCount();
    number(4, 4, ticks / configTICK_RATE_HZ, 11);
    number(27, 4, ticks, 11);
    hdmi_put_at(59, 4, led_mode == BLINK ? "AUTO " : led_mode == ON ? "ON   " : "OFF  ", 14, 0);
    hdmi_put_at(66, 4, (GPIO->ODR & 1u) ? " * " : "   ", 0, (GPIO->ODR & 1u) ? 10 : 8);
    for (unsigned i = 0; i < N_TASKS; ++i) {
        unsigned row = 9 + 2*i;
        hdmi_put_at(23, row, state_name(i), 10, 0);
        number(38, row, switches[i], 11);
        number(59, row, uxTaskGetStackHighWaterMark(handles[i]), 14);
    }
    number(19, 20, jobs, 11);
    number(56, 20, pi_micro, 11);
    number(24, 22, sw_avg, 14);
    number(56, 22, xPortGetFreeHeapSize(), 14);
    hdmi_put_at(22, 27, "                        ", 7, 0);
    hdmi_put_at(22, 27, last_command, 15, 0);
    ++frames;
}

static void screen(void *arg)
{
    (void)arg;
    for (;;) {
        xSemaphoreTake(io, portMAX_DELAY);
        if (!blanked) dashboard();
        xSemaphoreGive(io);
        vTaskDelay(SCREEN_TICKS);
    }
}

static int equal(const char *a, const char *b)
{
    while (*a && *a == *b) { ++a; ++b; }
    return *a == *b;
}

static void field(const char *label, unsigned value)
{
    uart_puts(label);
    uart_putdec(value);
}

static void print_switch(void)
{
    field("SWITCH n=", SAMPLES);
    field(" min=", sw_min); field(" avg=", sw_avg); field(" max=", sw_max);
    uart_puts(" cycles\r\n");
}

static void command(const char *line)
{
    blanked = 0;
    if (equal(line, "ps")) {
        last_command = "ps";
        uart_puts("PS name state switches stack_min_words\r\n");
        for (unsigned i = 0; i < N_TASKS; ++i) {
            uart_puts(names[i]); uart_putc(' '); uart_puts(state_name(i));
            field(" ", switches[i]); field(" ", uxTaskGetStackHighWaterMark(handles[i]));
            uart_puts("\r\n");
        }
    } else if (equal(line, "led on") || equal(line, "led off") || equal(line, "led auto")) {
        taskENTER_CRITICAL();
        led_mode = equal(line, "led on") ? ON : equal(line, "led off") ? OFF : BLINK;
        if (led_mode != BLINK) GPIO->ODR = led_mode;
        taskEXIT_CRITICAL();
        last_command = led_mode == ON ? "LED ON" : led_mode == OFF ? "LED OFF" : "LED AUTO";
        uart_puts(last_command);
        field(" gpio=", GPIO->ODR & 1u);
        uart_puts("\r\n");
    } else if (equal(line, "clear")) {
        blanked = redraw = 1;
        hdmi_set_color(15, 0);
        hdmi_clear();
        uart_puts("HDMI CLEARED (next command resumes)\r\n");
    } else if (equal(line, "screen")) {
        hdmi_dump();
        last_command = "screen";
    } else if (equal(line, "info")) {
        last_command = "info";
        field("INFO BX71 RV32I FreeRTOS " tskKERNEL_VERSION_NUMBER " Hz=", BX71_CPU_HZ);
        field(" tick_hz=", configTICK_RATE_HZ); field(" heap_free=", xPortGetFreeHeapSize());
        uart_puts("\r\n"); print_switch();
    } else {
        last_command = "help";
        uart_puts("ps | led on | led off | led auto | clear | info | screen\r\n");
    }
}

static void console(void *arg)
{
    (void)arg;
    measure_switch();
    xSemaphoreTake(io, portMAX_DELAY);
    print_switch();
    uart_puts("BX71> ");
    xSemaphoreGive(io);
    char buf[32];
    unsigned used = 0, overflow = 0, first = 1;
    TickType_t last = xTaskGetTickCount();
    for (;;) {
        int c;
        while ((c = uart_getc_nonblock()) >= 0) {
            if (c == '\r' || c == '\n') {
                if (!used && !overflow) continue;
                buf[used] = '\0';
                xSemaphoreTake(io, portMAX_DELAY);
                uart_puts("\r\n");
                if (overflow) uart_puts("Line too long\r\n");
                else command(buf);
                uart_puts("BX71> ");
                xSemaphoreGive(io);
                used = overflow = 0;
            } else if (c == '\b' || c == 127) {
                if (used) { --used; uart_puts("\b \b"); }
            } else if (c >= ' ' && c <= '~') {
                if (used + 1 < sizeof buf) { buf[used++] = (char)c; uart_putc((char)c); }
                else overflow = 1;
            }
        }
        TickType_t now = xTaskGetTickCount();
        if ((first && pulses && frames && jobs) || (!first && (now - last) >= LOG_TICKS)) {
            first = 0;
            last = now;
            xSemaphoreTake(io, portMAX_DELAY);
            field("\r\n[RTOS] ticks=", now);
            field(" led=", pulses); field(" frames=", frames); field(" jobs=", jobs);
            field(" pi_micro=", pi_micro);
            uart_puts("\r\nBX71> ");
            for (unsigned i = 0; i < used; ++i) uart_putc(buf[i]);
            xSemaphoreGive(io);
        }
        vTaskDelay(1);
    }
}

int main(void)
{
    portDISABLE_INTERRUPTS();
    __asm volatile ("csrw mtvec, %0" :: "r"(freertos_risc_v_trap_handler) : "memory");
    uart_init(BX71_UART_DIV);
    uart_puts("FreeRTOS " tskKERNEL_VERSION_NUMBER "\r\n");
    GPIO->MODE = 1;
    GPIO->ODR = 0;
    io = xSemaphoreCreateMutex();
    configASSERT(io);
    configASSERT(xTaskCreate(heartbeat, names[LED], 192, NULL, 3, &handles[LED]) == pdPASS);
    configASSERT(xTaskCreate(console, names[SHELL], 384, NULL, 3, &handles[SHELL]) == pdPASS);
    configASSERT(xTaskCreate(screen, names[SCREEN], 320, NULL, 2, &handles[SCREEN]) == pdPASS);
    configASSERT(xTaskCreate(compute, names[MATH], 192, NULL, 1, &handles[MATH]) == pdPASS);
    vTaskStartScheduler();
    panic("scheduler", 0);
}
