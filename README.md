# BX71 上的五级流水 RISC-V 计算机

最后更新 2026-12-25 16:10 +08:00

在小梅哥 BX71 的 XC7Z010 上，用 FPGA 实现一颗 RV32I 处理器。它从片内 RAM 取指，执行 C 程序和 FreeRTOS，驱动板载绿灯和 HDMI 字符屏。板上自带的 ARM 负责加载程序和转发串口，任务调度与计算都在 RISC-V 上完成。

**先看** [论文数据和验收记录](docs/m5/README.md) · [地址表与代码导读](docs/bx71_m5_map.md) · [FreeRTOS 四个任务](software/bx71_tests/freertos_demo/README.md)

![BX71 硬件与软件分工](docs/assets/bx71-system.svg)

## 先让板子跑起来

在本仓库根目录用 PowerShell 7 执行。连接板载 Type-C，关闭占用 COM14 的串口助手。看大屏时，将板子的 J2 接到显示器的 HDMI 输入并选中对应信号源。电脑 HDMI 接口可以继续使用。

本机 `fpga/bx71/out` 已有匹配的比特流和 XSA 时，直接运行演示。新克隆的仓库需要先按下节生成这两个文件。

```powershell
# 配置 FPGA，加载 FreeRTOS，自动测试六条串口命令
.\fpga\bx71\scripts\run_bx71_riscv.ps1 -App freertos_demo -TestShell -Seconds 10
```

脚本结束后板子继续运行。用串口助手打开 COM14，设置 115200、8 数据位、无校验、1 停止位、无流控，关闭本地回显。输入 `ps` 查看任务，`led on` 常亮、`led off` 熄灭、`led auto` 恢复闪烁。`clear` 暂停屏幕刷新并清空内容，`info` 恢复面板并打印频率和切换周期。

同一块板不断电时可以只替换程序。每次切换都重新启动 RISC-V，最后一条让答辩面板留在板上。

```powershell
$run = '.\fpga\bx71\scripts\run_bx71_riscv.ps1'
& $run -Hot -App rv32i_selftest
& $run -Hot -App hdmi_demo
& $run -Hot -App stopwatch -Seconds 15
& $run -Hot -App freertos_demo -TestShell
```

供电中断后重新运行不带 `-Hot` 的命令。加载器只配置 FPGA 和片内存储，不写 QSPI 或 SD 卡。换串口用 `-Port COMxx`。直接加载自己用新地址表编译的程序可用 `-BinFile 路径`。

## 从源码复现

- Windows 端用 Vivado 2024.2、XSDB、Python 3 和 PowerShell 7。xPack RISC-V GCC 15.2.0 默认放在仓库同级的 `tools/xpack-riscv-none-elf-gcc-15.2.0-1/bin`。ARM 转发程序用 STM32CubeIDE 附带的 GNU Arm 汇编器和链接器，也可设置 `ARM_GNU_BIN`。
- [SDK 脚本](software/bx71_sdk/build_app.ps1) 编译 RV32I、Zicsr、Zifencei，ABI 为 ilp32。GCC 可能提示单个片内 RAM 段可读写执行，以及官方端口将定时器地址转为 32 位指针，详见[内核来源与配置](software/freertos/README.md)。
- 默认 Vivado 在本机 E 盘。仿真会重新编译四份加速版固件，另外验证 CSR、异常返回、定时器、串口、整帧像素和物理串行器模型。仿真程序与实板程序分目录存放。

```powershell
.\fpga\bx71\scripts\verify.ps1
$env:PROCESSOR_ARCHITECTURE = 'AMD64'
& 'E:\100ProgramSoftware\xilinx\Vivado\2024.2\bin\vivado.bat' -mode batch -nojournal -nolog -source fpga/bx71/build_bx71_riscv.tcl
```

检查 Vivado 输出包含 `BX71 RISC-V SOC BUILD COMPLETE`，再加载。重建会刷新生成工程和报告。可设置 `BX71_WORK` 为独立工作目录，构建产物放在该目录的 `out` 下，加载时传入 `-OutDir`。

## 复测和取图

以下工具需要 Python 的 pyserial，使用前先释放串口。回读工具把板上 2,400 格字符、颜色和同版本字库还原成 SVG，输出中不包含线缆、显示器或物理电平信息。

```powershell
python fpga/bx71/scripts/screen.py fpga/bx71/out/dashboard.svg
python fpga/bx71/scripts/soak.py --seconds 120 fpga/bx71/out/stability
# 板上运行 hdmi_demo 时使用
python fpga/bx71/scripts/screen.py --demo fpga/bx71/out/selftest.svg
```

## 版本和来源

私有学习工程，五级流水线来自原有 Quartus 工程。保留[原作者记录](docs/original_readme.md)、[早期移植评估](docs/bx71_port_audit.md)、[原架构导读](docs/architecture_notes.md)和 `fpga/prj/quartus` 供对照。历史文档的 64 KiB 地址、旧版 `bin_init.mem`、`software/asm_c` 的链接脚本均针对早期系统。M5 使用新 SDK 与 128 KiB 地址表，旧二进制需要重新适配。原工程的 Cache、SDRAM 和 Quartus 顶层未接入这版 BX71，也未随本次验收。
