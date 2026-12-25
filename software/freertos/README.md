# BX71 使用的 FreeRTOS 内核

最后更新 2026-12-25 16:00:00 +08:00

这里保留了 [FreeRTOS-Kernel V11.2.0 官方源码](https://github.com/FreeRTOS/FreeRTOS-Kernel/tree/0adc196d4bd52a2d91102b525b0aafc1e14a2386) 的一个子集。原版权声明与 [MIT 许可证](LICENSE.md) 保留在本目录。项目的板级配置、任务以及测量逻辑单独放在 [freertos_demo](../bx71_tests/freertos_demo/README.md)。

- 内核使用 `tasks.c`、`queue.c`、`list.c`、`timers.c` 和 `include/*.h`。示例用硬件定时器提供系统节拍，关闭了不需要的软件定时器任务。
- 堆用 `portable/MemMang/heap_4.c`。端口用 `portable/GCC/RISC-V` 下的 `port.c`、`portASM.S`、`portmacro.h`、`portContext.h` 及 `chip_specific_extensions/RISCV_MTIME_CLINT_no_extensions`。
- 端口从 `mhartid` 读出 0。系统节拍由 `mtime` 和 `mtimecmp` 产生，地址分别为 `0x24000` 和 `0x24008`。这两个地址在应用的 `FreeRTOSConfig.h` 中单独指定。
- GCC 在官方 `port.c` 中会提示把 64 位的比较寄存器地址转为 32 位指针。本板只有一个处理器核，实际地址 `0x24008` 可完整放入 RV32 地址。升级内核或更换平台后要重新核对。
