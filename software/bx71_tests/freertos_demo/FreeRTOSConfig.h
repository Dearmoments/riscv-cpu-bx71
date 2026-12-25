#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H

#include "bx71_bsp.h"

#define configCPU_CLOCK_HZ                   BX71_CPU_HZ
#define configMTIME_BASE_ADDRESS             0x24000UL
#define configMTIMECMP_BASE_ADDRESS          0x24008UL
#ifdef BX71_SIM
    #define configTICK_RATE_HZ               2000U
    #define configTOTAL_HEAP_SIZE            (8U * 1024U)
#else
    #define configTICK_RATE_HZ               200U
    #define configTOTAL_HEAP_SIZE            (24U * 1024U)
#endif
#define configTICK_TYPE_WIDTH_IN_BITS        TICK_TYPE_WIDTH_32_BITS
#define configUSE_PREEMPTION                 1
#define configUSE_TIME_SLICING               1
#define configUSE_IDLE_HOOK                  0
#define configUSE_TICK_HOOK                  0
#define configMAX_PRIORITIES                 4
#define configMINIMAL_STACK_SIZE             160U
#define configISR_STACK_SIZE_WORDS           256U
#define configMAX_TASK_NAME_LEN              12
#define configCHECK_FOR_STACK_OVERFLOW       2
#define configUSE_MALLOC_FAILED_HOOK         1
#define configUSE_MUTEXES                    1
#define configUSE_TIMERS                     0
#define INCLUDE_vTaskDelay                   1
#define INCLUDE_xTaskDelayUntil              1
#define INCLUDE_vTaskSuspend                 1
#define INCLUDE_eTaskGetState                1
#define INCLUDE_uxTaskGetStackHighWaterMark  1

void bx71_switch_in(const void *tcb);
void bx71_assert(unsigned line) __attribute__((noreturn));
#define traceTASK_SWITCHED_IN() bx71_switch_in(pxCurrentTCB)
#define configASSERT(x) do { if (!(x)) bx71_assert(__LINE__); } while (0)

#endif
