# BX71 RISC-V CPU (RV32I 5-Stage Pipeline)

> 私人仓库（Private）：整理自 `34-RISC-V CPU` 项目的核心 SystemVerilog RTL、自定义 Avalon 总线、Cache 子系统、基础外设、仿真脚本、C/汇编测试程序及架构/移植评估文档，面向 **小梅哥 BX71 (Zynq XC7Z010-CLG400)** 移植与后续迭代。

## 1. 项目简介与当前状态

- **指令集**：RV32I 基础整数指令集（M/C 扩展与中断/异常模块目前为空壳待补全）。
- **微架构**：经典五级流水线（**IF → ID → EX → MA → WB**），支持数据前递（Forwarding）、Load-Use 冒险检测与 NOP 注入、分支跳转冲刷及非对齐访存拆分。
- **互联与存储**：
  - 自定义类 Avalon 握手机制总线（`avl_bus_n2n`：N-to-1 轮询/优先级仲裁 + 1-to-N 地址前缀译码，高有效 `request_ready`）。
  - 独立编写的 Cache 子系统（`cache_arb` / `cache_rw` / `cache_ri` / `cache_ctr`）与 `cpu_biu` 地址分发模块。
  - `core_test` 最小可验证 SoC 顶层：64 KB 真双口片上 RAM + 32-bit GPIO + UART（仅 TX）。
- **目标平台**：原工程基于 Altera Cyclone 10 (`10CL025YU256C8`) / Quartus + ModelSim；计划迁移至 **Xilinx Vivado 2024.2 + BX71 (`XC7Z010-1CLG400`)**。单核 `core` 在 Vivado 参考综合约 **2,028 LUT / 703 FF / 0 Latch**，在 XC7Z010（17,600 LUT / 60 BRAM36）上余量充裕。

## 2. 系统架构视图

```mermaid
flowchart LR
  subgraph SW["RISC-V 软件测试 (software/asm_c)"]
    CProg["RV32I C / ASM 程序<br/>(Fib / FFT / printf / 流水灯)"]
  end

  subgraph SoC["core_test 最小系统顶层 (fpga/rtl/core_test/core_test.sv)"]
    Core["五级流水核 core<br/>IF -> ID -> EX -> MA -> WB"]
    RAM["64 KB 真双口主存<br/>avl_dual_port_ram"]
    Bus["Avalon 总线矩阵<br/>avl_bus_n2n (1M -> 4S)"]
    GPIO["GPIO (0x0001_0000)"]
    UART["UART TX (0x0001_8000)"]
  end

  subgraph Ext["扩展子系统 (尚未在 cpu.sv 完成顶层接线)"]
    BIU["cpu_biu 地址路由"]
    Cache["I-Cache / D-Cache<br/>(cache_arb / rw / ri / ctr)"]
  end

  CProg -. "bin2mif / PS BRAM 加载" .-> RAM
  Core -- "avl_m0_istr (Port B 直连)" --> RAM
  Core -- "avl_m1_data" --> Bus
  Bus -- "Slave 0 (0x0000_0000)" --> RAM
  Bus -- "Slave 1 (0x0001_0000)" --> GPIO
  Bus -- "Slave 2 (0x0001_8000)" --> UART
  Core -. "后续集成" .-> BIU
  BIU -.-> Cache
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
│   ├── rtl/
│   │   ├── core/                 # 五级流水核心 (core / if / id / ex / ma / wb)
│   │   ├── bus/                  # 自定义 Avalon 总线 (avl_bus_n2n / n21 / 12n / interface)
│   │   ├── cache/                # Cache 控制器与存储封装 (cache / rw / ri / arb / ctr)
│   │   ├── cpu/                  # CPU 集成骨架 (cpu.sv / cpu_biu.sv)
│   │   ├── core_test/            # 最小系统集成顶层、双口 RAM 封装及原 Quartus IP
│   │   ├── peripheral/           # GPIO / UART / SDRAM 控制器
│   │   ├── fifo/                 # 同步 FIFO (fifo_sync / fifo_sync_bypass)
│   │   ├── mux/                  # 参数化多路选择器
│   │   ├── ram/                  # 通用双口 RAM 抽象 (dualPortRam.sv)
│   │   └── config/ & define/     # 全局宏与器件配置
│   ├── tb/                       # core / cache / bus / core_test 仿真测试平台
│   ├── sim/                      # ModelSim 仿真脚本 (.tcl / .bat)
│   └── prj/quartus/              # 原 Quartus 分项工程配置 (.qpf / .qsf / .sdc)
└── software/
    ├── asm_c/                    # 4 套 RV32I 测试程序 (算术/FFT/标准库printf/流水灯)
    └── tools/bin2mif/            # 二进制转 MIF 工具源码 (bin2mif.c)
```

> 本仓库仅包含干净的核心源码、测试脚本与架构文档，已排除参考书籍 PDF、第三方参考核、编译缓存（`db/`、`*.runs/`）、巨型波形文件（`*.wlf`、`transcript`）及重复静态库（`*.a`）。

## 4. `core_test` 地址映射与时钟规范

- **初始 PC**：`0x0000_0000`；**时钟域**：单时钟域（原设计 50 MHz 经 PLL 分频至 `20 MHz`）；**复位**：低有效（`!rest`）。

| 区域 | 总线路径 | 基址 ~ 末址 | 空间 | 寄存器说明 |
| :--- | :--- | :--- | :---: | :--- |
| 指令 RAM | `avl_m0_istr` → RAM Port B | `0x0000_0000` ~ `0x0000_FFFF` | 64 KB | 统一主存（按 `addr[15:2]` 寻址） |
| 数据 RAM | `avl_bus_n2n` Slave 0 → RAM Port A | `0x0000_0000` ~ `0x0000_FFFF` | 64 KB | 支持 4-bit 字节写使能 |
| GPIO | `avl_bus_n2n` Slave 1 → `gpio_inst0` | `0x0001_0000` ~ `0x0001_7FFF` | 32 KB | `+0x0` ODR、`+0x4` IDR、`+0x8` MODE |
| UART | `avl_bus_n2n` Slave 2 → `uart_inst0` | `0x0001_8000` ~ `0x0001_FFFF` | 32 KB | `+0x0` DIV、`+0x4` SR、`+0x8` DR、`+0xC` COUNT（仅 TX） |

## 5. 阅读与移植顺序

1. **架构与移植清单**：优先阅读 [docs/architecture_notes.md](docs/architecture_notes.md) 与 [docs/bx71_port_audit.md](docs/bx71_port_audit.md)。
2. **核心 RTL 入口**：从 [fpga/rtl/core_test/core_test.sv](fpga/rtl/core_test/core_test.sv) 和 [fpga/rtl/core/core.sv](fpga/rtl/core/core.sv) 入手，依次跟踪 IF/ID/EX/MA/WB 与 `avl_bus_n2n`。
3. **BX71 (Vivado 2024.2) 移植关键改动**（详见 `docs/bx71_port_audit.md` 第 2、5、6 节）：
   - 将 `PLL.v` (`altpll`) 与 `ram.v` (`altsyncram`) 替换为 Xilinx Clocking Wizard / Zynq `FCLK_CLK0` 与 True Dual-Port BMG（1 拍读延迟、关闭 Output Register）；
   - 修复 Vivado SystemVerilog 严格语法项（如 `gpio.sv` 的 `inout logic` 改为 `inout wire [31:0]`、移除 `avl_bus_type.sv` 包外全局 demo 数组、补齐异步复位漏项）；
   - 推荐由 Zynq PS 通过 `AXI BRAM Controller` 在复位期间向双口 RAM 热加载 `.bin` 镜像并桥接板载 `COM14` 串口，免去每次改 C 程序都重新综合比特流。

## 6. 软件编译与仿真入口

- **C / 汇编测试程序**位于 `software/asm_c/`（`-march=rv32i`，链接脚本 `LinkScript.lds` 起始地址 `0x0`，栈顶 `sp = 0x10000`）。需安装 Windows/Linux 下的 `riscv-none-elf-gcc` / `riscv-none-embed-gcc` 工具链并提供对应的 `libc`/`libm`/`libgcc`。
- **ModelSim 仿真脚本**位于 `fpga/sim/`（`core_if`、`core`、`cache`、`bus_n2n`、`core_test`），执行前需根据本地目录与工具路径微调 `.tcl` 中的路径与库引用（`core_test` 原仿真依赖 Altera `altera_mf.v`，迁往 Vivado 后请改用 Xilinx `xsim` 或 BRAM 行为模型）。
