# 唐峰 34-RISC-V CPU 技术文档

最后更新：2026-07-06 23:18:00 +08:00

## 项目卡片

| 项目 | 内容 |
|---|---|
| 项目代号 | `TF34-RISCV-CPU` |
| 原始位置 | `唐峰/记录/34-RISC-V CPU` |
| 项目性质 | SystemVerilog 自研 RISC-V CPU 毕业设计 |
| 核心目标 | 在 FPGA 上实现可运行 C 程序的 RV32 CPU、cache、Avalon 总线和简单外设 |
| 主要入口 | `01_code/fpga/prj/quartus/10CL025YU256C8` |
| 当前判断 | 可定位 Quartus / ModelSim / Makefile 入口，已做代码阅读与注释，尚未编译验证 |

## 一句话总结

这是一个以 RV32I 基础指令为主线的 FPGA CPU 设计：核心采用 IF、ID、EX、MA、WB 五级流水，
外侧配套自写 Avalon 总线、cache、RAM、GPIO、UART 和若干测试程序。项目 README 记录显示，
作者曾跑通过斐波那契、FFT 和 `printf` 标准库相关程序，说明它不是单纯教学片段，而是尝试做成
可执行软件的完整小型处理器系统。

## 目录导航

| 位置 | 作用 | 处理建议 |
|---|---|---|
| `01_code/README.md` | 作者项目进度记录和系统框图 | 先读，理解设计完成度 |
| `01_code/fpga/rtl` | CPU、cache、bus、外设 RTL | 主要代码阅读入口 |
| `01_code/fpga/prj/quartus/10CL025YU256C8` | Quartus 分项工程 | 后续构建入口 |
| `01_code/fpga/tb` | 模块测试代码 | 做仿真验证时再展开 |
| `01_code/fpga/sim` | ModelSim 脚本目录 | 需要 ModelSim 10.4 环境 |
| `01_code/asm&c` | RISC-V 侧 C/汇编测试程序 | 可用于功能回归 |
| `02_时序图` | cache、CSR、Avalon 时序图 | 读 cache/bus 时对照 |
| `03_资料` | RISC-V、JTAG、SystemVerilog、newlib 资料 | 资料型参考 |
| `04_别人的代码` | 第三方/参考代码 | 默认不改，只作参考 |

## 架构视图

```mermaid
flowchart LR
  CTest["C/ASM 测试程序"] --> CoreTest["core_test 顶层"]
  CoreTest --> Core["五级流水 core"]
  Core --> IF["IF 取指/预取"]
  Core --> ID["ID 译码/寄存器/CSR"]
  Core --> EX["EX ALU/旁路/跳转"]
  Core --> MA["MA LSU/Avalon"]
  Core --> WB["WB 回写"]
  Core --> IBus["指令 Avalon"]
  MA --> DBus["数据 Avalon"]
  IBus --> Bus["avl_bus_n2n"]
  DBus --> Bus
  Bus --> RAM["双口 RAM"]
  Bus --> GPIO["GPIO"]
  Bus --> UART["UART"]
  Bus --> Cache["cache 子系统"]
```

## 核心实现说明

| 模块 | 短路径 | 角色 |
|---|---|---|
| CPU 总集成 | `rtl/cpu/cpu.sv` | 预留 CPU 顶层，实例化 core、I-cache、D-cache、BIU 的骨架尚未完全接线 |
| CPU BIU | `rtl/cpu/cpu_biu.sv` | 指令/数据两路地址映射，把访问分到 cache、外设、fast memory、debug ROM 等区域 |
| 流水顶层 | `rtl/core/core.sv` | 连接 IF/ID/EX/MA/WB 五级流水和 CSR、Avalon 接口 |
| IF | `rtl/core/core_if.sv` | 维护 PC、预取、等待队列、移位缓冲，支持 16/32 位指令拼接 |
| ID | `rtl/core/core_id.sv` | 压缩指令扩展、立即数生成、寄存器/CSR 读、冒险检测、控制信号生成 |
| EX | `rtl/core/core_ex.sv` | ALU、旁路、分支判断、跳转 flush、EX/MEM 寄存器生成 |
| MA/LSU | `rtl/core/core_ma*.sv` | 生成读写命令，处理非对齐 byte/half/word 访问和读数据扩展 |
| WB | `rtl/core/core_wb.sv` | 在 ALU/CSR 结果和 load 数据之间选择最终回写值 |
| cache 顶层 | `rtl/cache/cache.sv` | 组合 arb、rw、ri、ctr 四部分，负责命中路径、替换路径和控制寄存器 |
| cache 快路径 | `rtl/cache/cache_rw.sv` | tag/DRE/data RAM 探测，命中则本地返回，miss/IO/unreadable 交给 ri |
| Avalon 总线 | `rtl/bus/avl_bus_n2n.sv` | N-to-1 仲裁 + 1-to-N 地址译码的通用总线桥 |
| 集成测试顶层 | `rtl/core_test/core_test.sv` | 连接 core、RAM、GPIO、UART 和数据总线，适合作为上板/仿真入口 |

## 流水线要点

| 阶段 | 输入输出 | 关键行为 |
|---|---|---|
| IF | `fd_*` | 维护 PC，处理 EX 跳转和 flush，使用 wait FIFO 与 shift buffer 管理取指返回 |
| ID | `de_*` | 将指令拆成统一控制 bundle；load-use 冒险时插入 NOP |
| EX | `em_*` | 选择旁路数据，计算 ALU 结果和跳转地址，产生 flush |
| MA | `mw_*` | 对 Avalon 发起 load/store，并等待命令被接受 |
| WB | `wb_*` | 写回寄存器和 CSR，结果回送 ID 供下一轮读写 |

## 工程入口

| 工程 | 顶层 | 用途 |
|---|---|---|
| `01_cache/prj.qpf` | `cache` | 单独综合/验证 cache |
| `02_core/prj.qpf` | `core` | 单独综合/验证 CPU 核 |
| `03_bus/prj.qpf` | `avl_bus_n2n` | 单独综合/验证 Avalon 总线 |
| `04_cpu/prj.qpf` | `cpu_biu` | CPU 总线接口/SoC 方向实验 |
| `05_core_test/prj.qpf` | `core_test` | 集成 core、RAM、GPIO、UART 的推荐验证入口 |

## 代码注释覆盖

本轮只注释作者核心 RTL，不改第三方参考代码、不改 Quartus 生成目录、不改已有用户改动的 C 示例。

| 文件 | 注释重点 |
|---|---|
| `rtl/cpu/cpu_biu.sv` | 指令/数据地址映射和后续移植关注点 |
| `rtl/core/core.sv` | 五级流水边界和各阶段职责 |
| `rtl/core/core_if.sv` | 预取队列、PC 选择优先级 |
| `rtl/core/core_id.sv` | 译码职责、fd_ready stall gate、NOP 注入 |
| `rtl/core/core_ex.sv` | 旁路、ALU、跳转 flush 关系 |
| `rtl/core/core_ma_lsu.sv` | 非对齐访问拆分和读数据重组 |
| `rtl/cache/cache.sv` | arb/rw/ri/ctr 四块职责 |
| `rtl/cache/cache_rw.sv` | cache hit/miss/IO 慢路径状态机 |
| `rtl/bus/avl_bus_n2n.sv` | N-to-1 + 1-to-N 总线组合方式 |
| `rtl/bus/avl_bus_12n.sv` | 地址前缀译码和读响应 sel FIFO |

## 可运行性判断

| 项目 | 判断 |
|---|---|
| Quartus 工程 | 入口明确，但需要本机 Quartus 版本和器件库匹配后才能确认可综合 |
| ModelSim 仿真 | `fpga/sim` 说明要求 ModelSim 10.4，尚未执行 |
| C/ASM 测试 | `asm&c` 下有算术、FFT、标准库、流水灯等测试程序，适合作为 CPU 功能回归 |
| 上板集成 | `core_test` 是最像系统级验证的入口，建议优先验证 |
| 第三方参考 | `04_别人的代码` 不作为本项目可运行判断依据 |

## 接手顺序

1. 读 `01_code/README.md` 和本文的“架构视图”。
2. 从 `rtl/core/core.sv` 看五级流水连线，再分别打开 IF、ID、EX、MA、WB。
3. 对照 `02_时序图` 阅读 `cache_rw.sv` 和 `cache_ri.sv`。
4. 打开 `05_core_test/prj.qpf`，先确认顶层、器件和 QSF 引用路径。
5. 用 `asm&c/01_arit_istr` 或 `asm&c/02_fft` 做最小功能回归。
6. 如需继续补注释，下一批优先覆盖 `core_id_istr_dc.sv`、`core_ex_bypass.sv`、`cache_ri.sv` 和 `core_test.sv`。

## 风险与待核查

- `rtl/cpu/cpu.sv` 目前更像未完全接线的集成骨架，真实系统验证应优先看 `core_test.sv`。
- `asm&c/01_arit_istr/main.c` 在当前工作区已有未提交改动，本轮未触碰。
- cache 子系统较复杂，本文只完成主路径注释；替换策略和控制寄存器还需要进一步细读 `cache_ri.sv`、`cache_ctr.sv`。
- 本轮未运行 Quartus、ModelSim、Makefile 或上板测试，所有“可运行”均为入口级判断。

