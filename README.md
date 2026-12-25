# BX71 RISC-V CPU (RV32I 5-Stage Pipeline)

> 私人仓库（Private）：整理自 `34-RISC-V CPU` 项目的核心 SystemVerilog RTL、自定义 Avalon 总线、Cache 子系统、基础外设、仿真脚本、C/汇编测试程序及架构/移植评估文档，面向 **小梅哥 BX71 (Zynq XC7Z010-CLG400)** 移植与后续迭代。

## 1. 项目简介与当前状态

- **指令集**：RV32I 基础整数指令集（M/C 扩展与中断/异常模块目前为空壳待补全）。
- **微架构**：经典五级流水线（**IF → ID → EX → MA → WB**），支持数据前递（Forwarding）、Load-Use 冒险检测与 NOP 注入、分支跳转冲刷及非对齐访存拆分。
- **互联与存储**：
  - 自定义类 Avalon 握手机制总线（`avl_bus_n2n`：N-to-1 轮询/优先级仲裁 + 1-to-N 地址前缀译码，高有效 `request_ready`）。
  - 独立编写的 Cache 子系统（`cache_arb` / `cache_rw` / `cache_ri` / `cache_ctr`）与 `cpu_biu` 地址分发模块。
  - `core_test` 最小可验证 SoC 顶层：64 KB 真双口片上 RAM + 32-bit GPIO + UART（仅 TX）。
- **目标平台**：原工程基于 Altera Cyclone 10 (`10CL025YU256C8`) / Quartus + ModelSim；**现已完成 Xilinx Vivado 2024.2 + 小梅哥 BX71 (`XC7Z010-1CLG400`) 移植并真机跑通**。完整 Zynq+RV32I 混合 SoC 布局布线占用 **3,605 LUT (20.48%) / 2,506 FF (7.12%) / 0 Latch / 16 块 BRAM36 (26.67%) / 0 DSP**，20 MHz 主频下 **WNS = +20.495 ns、TNS = 0**（极限 Fmax ≈ 33.9 MHz）。

## 2. 系统架构视图（BX71 Zynq-Assisted 混合 SoC）

```mermaid
flowchart LR
  subgraph Host["Windows 宿主机 (Vivado 2024.2 / xsdb)"]
    Bin["RV32I .bin 镜像<br/>(0.1s 免综合热加载)"]
    COM["COM14 串口监视<br/>(115200 8N1)"]
  end

  subgraph PS["Zynq PS7 (ARM Cortex-A9 / 20 MHz FCLK0)"]
    GP0["M_AXI_GP0"]
    UART1["PS UART1 (MIO48/49 -> CH9102F)"]
  end

  subgraph PL["Zynq PL (XC7Z010) - fpga/bx71/"]
    BRAMCtrl["AXI BRAM Controller<br/>(0x4000_0000, 64 KB)"]
    CtrlAXI["bx71_riscv_ctrl_axi<br/>(0x43C0_0000, 复位/PC/GPIO/1KB UART FIFO)"]
    RAM["bx71_avl_dual_port_ram<br/>(XPM 64 KB 真双口 BRAM)"]
    Core["RV32I 五级流水核 core<br/>IF -> ID -> EX -> MA -> WB"]
    Bus["avl_bus_n2n (1M -> 4S)"]
    GPIO["GPIO (0x0001_0000 -> P3 GPIO1)"]
    UART["UART TX (0x0001_8000 -> P15 + FIFO)"]
  end

  Bin -- "JTAG dow -data" --> GP0
  GP0 --> BRAMCtrl
  GP0 --> CtrlAXI
  BRAMCtrl -- "cpu_run=0 时接管 Port A" --> RAM
  Core -- "avl_m0_istr (Port B)" --> RAM
  Core -- "avl_m1_data" --> Bus
  Bus -- "Slave 0" --> RAM
  Bus -- "Slave 1" --> GPIO
  Bus -- "Slave 2" --> UART
  UART -- "单拍字节捕获" --> CtrlAXI
  CtrlAXI -. "xsdb 转发" .-> UART1
  UART1 --> COM
```

原始系统设计框图见 [docs/assets/设计框图.png](docs/assets/%E8%AE%BE%E8%AE%A1%E6%A1%86%E5%9B%BE.png)。

## 3. 目录结构

```text
.
├── README.md                     # 项目总览与架构入口
├── docs/
│   ├── bx71_port_audit.md        # Quartus -> Vivado / BX71 (XC7Z010) 详细移植评估报告
│   ├── architecture_notes.md     # 模块职责、流水线要点与阅读顺序
│   ├── original_readme.md        # 原作者开发进度记录
│   ├── assets/                   # 原始架构框图与规划图
│   └── timing_diagrams/          # Avalon 总线、Cache 与 CSR 时序图 (.emf / .tim)
├── fpga/
│   ├── bx71/                     # ✅ BX71 (XC7Z010) Vivado 2024.2 移植工程与实板脚本
│   │   ├── build_bx71_riscv.tcl  # 一键构建 Vivado 2024.2 工程、比特流与 .xsa
│   │   ├── rtl/                  # bx71_avl_dual_port_ram / bx71_riscv_subsys / ctrl_axi / top
│   │   ├── xdc/bx71_riscv.xdc    # Bank 34 (3.3V) 引脚约束 (D9 LED, S3 Key, P15 UART, GPIO1)
│   │   ├── tb/                   # Vivado xsim 前仿真测试平台 (tb_bx71_riscv_subsys.sv)
│   │   ├── mem/bin_init.mem      # 默认 64 KB BRAM 初始化镜像 (04_流水灯 printf)
│   │   └── scripts/              # mif2mem.py、run_bx71_riscv.tcl/.ps1 一键热加载与 COM14 中继
│   ├── rtl/
│   │   ├── core/                 # 五级流水核心 (core / if / id / ex / ma / wb，已修复 Vivado 语法)
│   │   ├── bus/                  # 自定义 Avalon 总线 (avl_bus_n2n / n21 / 12n / interface)
│   │   ├── cache/                # Cache 控制器与存储封装 (cache / rw / ri / arb / ctr)
│   │   ├── cpu/                  # CPU 集成骨架 (cpu.sv / cpu_biu.sv)
│   │   ├── core_test/            # 原最小系统集成顶层与 Quartus IP
│   │   ├── peripheral/           # GPIO / UART (带字节捕获口) / SDRAM 控制器
│   │   ├── fifo/ & mux/ & ram/   # 同步 FIFO、多路选择器、通用双口 RAM 抽象
│   │   └── config/ & define/     # 全局宏与器件配置
│   ├── tb/                       # core / cache / bus / core_test 仿真测试平台
│   ├── sim/                      # ModelSim 仿真脚本 (.tcl / .bat)
│   └── prj/quartus/              # 原 Quartus 分项工程配置 (.qpf / .qsf / .sdc)
└── software/
    ├── asm_c/                    # 4 套 RV32I 测试程序 (算术/FFT/标准库printf/流水灯)
    └── tools/bin2mif/            # 二进制转 MIF 工具源码 (bin2mif.c)
```

> 本仓库仅包含干净的核心源码、测试脚本与架构文档，已排除参考书籍 PDF、第三方参考核、编译缓存（`db/`、`vivado_proj/`、`*.runs/`）、巨型波形文件（`*.wlf`、`transcript`）及重复静态库（`*.a`）。

## 4. 地址映射（RISC-V 侧 + Zynq PS 侧）

- **RISC-V 初始 PC**：`0x0000_0000`；**系统时钟**：单时钟域 `20 MHz`（来自 Zynq `FCLK_CLK0`，零 CDC）；**复位**：低有效（`sys_rst_n & cpu_run`）。

### 4.1 RISC-V 内部地址空间

| 区域 | 总线路径 | 基址 ~ 末址 | 空间 | 寄存器说明 |
| :--- | :--- | :--- | :---: | :--- |
| 指令 RAM | `avl_m0_istr` → RAM Port B | `0x0000_0000` ~ `0x0000_FFFF` | 64 KB | 统一主存（按 `addr[15:2]` 寻址） |
| 数据 RAM | `avl_bus_n2n` Slave 0 → RAM Port A | `0x0000_0000` ~ `0x0000_FFFF` | 64 KB | 支持 4-bit 字节写使能 |
| GPIO | `avl_bus_n2n` Slave 1 → `u_gpio` | `0x0001_0000` ~ `0x0001_7FFF` | 32 KB | `+0x0` ODR、`+0x4` IDR、`+0x8` MODE（`[3:0]` 引出到 `P14/N17/P16/R18`） |
| UART | `avl_bus_n2n` Slave 2 → `u_uart` | `0x0001_8000` ~ `0x0001_FFFF` | 32 KB | `+0x0` DIV、`+0x4` SR、`+0x8` DR、`+0xC` COUNT（物理脚 `P15` + PS 1KB FIFO 捕获） |

### 4.2 Zynq PS 控制与热加载地址空间（`M_AXI_GP0`）

| 地址 | 寄存器 | 权限 | 说明 |
| :--- | :--- | :---: | :--- |
| `0x4000_0000` ~ `0x4000_FFFF` | `RV32I_BRAM` | R/W | 64 KB 统一主存（当 `CTRL[0]=0` 保持 RISC-V 复位时由 PS 直接读写） |
| `0x43C0_0000` | `CTRL` | R/W | `[0]=cpu_run`（0=复位并开放 BRAM，1=运行）；`[1]` 写 1 清空 UART FIFO 与计数器 |
| `0x43C0_0004` | `STATUS` | RO | `[31:16]=0xB710`、`[14:4]=fifo_cnt`、`[3]=S3按键`、`[2]=full`、`[1]=empty`、`[0]=cpu_run` |
| `0x43C0_0008` / `0x43C0_000C` | `UART_POP` / `UART_PEEK` | RO | `[31]=valid`、`[7:0]=ASCII 字符`（读 `0x08` 弹出 1 字节） |
| `0x43C0_0010` / `0x14` / `0x18` | `UART_TX_TOTAL` / `GPIO_ODR` / `GPIO_MODE` | RO | 累计串口字节数与实时 GPIO 状态 |
| `0x43C0_001C` / `0x20` | `CYCLE_CNT` / `RISCV_PC` | RO | 运行周期计数器与实时取指 `PC` |

## 5. BX71 快速构建与真机热加载运行（Windows + Vivado 2024.2）

```powershell
# 1. 生成 BRAM 初始化文件与示例 .bin（源自 fpga/tb/core_test/file/bin.mif）
python fpga\bx71\scripts\mif2mem.py

# 2. 使用 Vivado 2024.2 一键综合、实现、生成比特流与 .xsa（输出至 fpga/bx71/out/）
& "E:\100ProgramSoftware\xilinx\Vivado\2024.2\bin\vivado.bat" -mode batch -nojournal -nolog -source fpga\bx71\build_bx71_riscv.tcl

# 3. 下载比特流、热加载 RV32I 程序并在 COM14 捕获实时 printf 输出
.\fpga\bx71\scripts\run_bx71_riscv.ps1

# 4. 替换任意新编译的 RV32I .bin（无需重新综合比特流）
.\fpga\bx71\scripts\run_bx71_riscv.ps1 -BinFile path\to\your_program.bin
```

**已完成的实板验收记录（BX71 `XC7Z010-1CLG400`, 2026-12-25）**：
- `xsim` 功能仿真：1.427 ms 输出 `Hello world,pi=3.141593`；
- 实板运行 `demo_04_printf.bin`：控制桥接握手 `0xB710`、BRAM 热加载通过，126 ms 运行 2,529,769 周期，捕获 2,375 字节并在板载 `COM14` 连续收到 **`Hello world,pi=3.141593`**，绿灯 `D9` 随串口输出闪烁；
- 免重烧比特流热替换独立 RV32I 短程序：实测 `GPIO_MODE=0xF`、`GPIO_ODR=0x5`、`PC=0x48`，37/37 字节无损捕获 **`BX71-RV32I HOTLOAD OK! GPIO_ODR=0x5`**。

## 6. 软件编译与进一步文档

- 详细硬件移植评估与已知待完善项（M/C 扩展、中断异常、Cache `cpu.sv` 联调）见 [docs/bx71_port_audit.md](docs/bx71_port_audit.md) 与 [docs/architecture_notes.md](docs/architecture_notes.md)。
- **C / 汇编测试程序**位于 `software/asm_c/`（`-march=rv32i`，链接脚本 `LinkScript.lds` 起始地址 `0x0`，栈顶 `sp = 0x10000`），可搭配 Windows 原生 xPack `riscv-none-elf-gcc` 编译生成 `.bin` 后直接用 `run_bx71_riscv.ps1` 热加载上板。
