# RISC-V CPU 移植评估报告（Quartus / Cyclone 10 → Vivado / Zynq-7010 BX71）

> 评估范围：`01_code/README.md`、`01_code/fpga/rtl`、`01_code/fpga/prj/quartus/10CL025YU256C8/05_core_test`、`01_code/asm&c`（忽略 `04_别人的代码` 与仿真生成物）。

## 1. README 与完成度摘录

### 1.1 核心进度与已跑通程序
依据 `01_code/README.md`（记录区间：2020-02-14 ~ 2020-04-29）：
- **2020-03-14**：Cache 基础功能测试完成（冲刷/关闭未做）。
- **2020-03-24 ~ 04-06**：完成 IF 取指与五级流水框架。
- **2020-04-12**：跑通斐波那契数列 C 程序（对应 `01_code/asm&c/01_arit_istr/main.c`）。
- **2020-04-13**：跑通 FFT 程序（`01_code/asm&c/02_fft`）及 C 标准库 `printf`（`01_code/asm&c/03_c_std_lib`）。
- **2020-04-27 ~ 04-29**：`avl_bus_n2n` 随机测试通过；Cache 换装 `i_avl_bus` 后重测通过；修复 Cache+CPU 访问总线 Bug 后跑过夜随机测试。
- **工程时间补充**：`01_code/asm&c/04_流水灯/main.c` 包含 GPIO + UART `printf` 代码（地址 `0x10000`/`0x18000`）；`05_core_test/prj.qsf` 创建于 2020-05-24 并启用了 SignalTap（`stp1.stp`）。
- **关键说明**：`01_code/README.md` **未明确区分仿真通过与真机上板通过**，且停更于 2020-04-29，仓库中无 Cyclone 10 真机验收记录。

### 1.2 已知 Bug 与未完成项
| 模块 | 状态与证据位置 |
| --- | --- |
| Cache 维护命令 | `cache_ri.sv:342-347, 416-423` 中 `state_writeBackAll`（全量冲刷）和 `state_clearAll`（关闭/清空）为空实现 |
| 中断 / 异常 | README 明确暂缓；`core.sv:245-248` 将 `exception_*` 接 `0`；`core_ex.sv:59-62` 端口未驱动内部逻辑；`core_id_istr_dc.sv:78-87` 未解码 `wfi`/`ebreak`/`ecall` |
| M / C 扩展 | `core_ex_alu_mul_div.sv` 为空模块；`core_id_istr_c2i.sv:6` 固定输出 `32'hFFFFFFFF` |
| CSR / 分支预测 | `core_test.sv:30-35` 中 `csr_*` 悬空；`core.sv:113-116` 分支预测接 `0` |
| UART 接收 | `uart.sv:94-96` 接收逻辑为空实现，仅支持 TX |
| `cpu.sv` 联调 | `01_code/fpga/rtl/cpu/cpu.sv` 为空壳未连线（详见第 6 节） |

### 1.3 原工程资源占用与主频
- **Cyclone 10 (`10CL025YU256C8G`)**：`01_code/README.md` 及 `05_core_test/` 均**无编译/综合报告（无 `.rpt`、无 `output_files/`）**，因此无实测 LE/M9K 与 Fmax 记录。`05_core_test/prj.out.sdc` 仅约束 `altera_reserved_tck`（20 ns / 50 MHz），未约束主时钟。
- **设计目标主频**：由 `PLL.v` 确认，板载 50 MHz 输入分频至 **20 MHz**（`c0`）。
- **Vivado 实测参考**：仓库遗留了一份针对 `7z020clg484-1` 的 Vivado 2019.1 单核综合报告（`01_code/fpga/prj/xilinx/prj_01_core/project_1/project_1.runs/synth_1/core_utilization_synth.rpt`），纯 `core` 资源占用仅 **2028 LUT（含 48 LUTRAM）、703 FF、0 Latch、0 BRAM、0 DSP**。迁往 Zynq-7010（17,600 LUT / 35,200 FF / 60 块 RAMB36E1）余量充裕，加 64 KB 主存约占 16 块 RAMB36E1。

---

## 2. Quartus 专属 IP 与原语清单

全文检索 `01_code/fpga/rtl` 和 `05_core_test` 确认：**不存在** `scfifo`、`dcfifo`、`lpm_mult`/`lpm_divide`、`ramstyle`/`romstyle`、`altshift_taps` 等其他 Altera 原语（FIFO 全为纯 SV 实现：`fifo_sync.sv`、`fifo_sync_bypass.sv`）。实际仅存在以下 3 处 IP 原语与若干工程附属件：

| 组件 / 原语 | 位置与引入链 | 用途与是否在 `core_test` 使用 | 关键参数 | Vivado 替换方案 |
| --- | --- | --- | --- | --- |
| `altpll` (`PLL`) | `rtl/core_test/pll/PLL.v` ← `PLL.qip`（附 `PLL.ppf`）；例化于 `core_test.sv:19-23` (`pll_inst0`) | 生成系统时钟（**已使用**） | `inclk0=50 MHz` (`20000 ps`)；`c0=20 MHz` (`×2 /5`, 50% duty, 0° phase)；`c1=200 MHz` (`×4 /1`, **未使用**)；`areset`/`locked` 未引出；`operation_mode="NORMAL"` | Clocking Wizard (MMCM/PLL) 或直接用 Zynq PS `FCLK_CLK0` |
| `altsyncram` (`ram`) | `rtl/core_test/ram/ram.v` ← `ram.qip`；封装于 `avl_dual_port_ram.sv:10-22` (`ram_inst0`)；顶层 `core_test.sv:38-45` | 64 KB 片上统一主存（**已使用**） | `BIDIR_DUAL_PORT`（真双口，单时钟 `clock0`，`M9K`）；`width_a/b=32`，`numwords_a/b=16384`（`widthad=14`，总 64 KB）；`width_byteena_a/b=4` (`byte_size=8`)；`outdata_reg_a/b="UNREGISTERED"`（**读延迟 1 周期**，地址/控制寄存在 `CLOCK0`）；同口 `NEW_DATA_WITH_NBE_READ`（Write-First）、异口 `DONT_CARE`；**初始化文件**：`init_file="../../../../../tb/core_test/file/bin.mif"` | Block Memory Generator（True Dual Port，32b×16384，Byte Write=8b，Write First，**关闭 Output Registers** 保持 1 拍延迟，`.coe` 初始化或 PS 写入） |
| `altsyncram` (`dualPortRam`) | `rtl/ram/dualPortRam.sv:45-91`（受 `` `ifdef FPGA_TYPE_ALTERA `` 控制，仅 `rtl/cache/` 使用） | Cache 数据/标签/DRE 存储（**`core_test` 未使用**；`rtl/config/config.sv:11` 设为 `FPGA_TYPE_NULL`，`FPGA_TYPE_XILINX` 为空） | `DUAL_PORT`（简双口 A 写 B 读），`byte_size=8`，`outdata_reg_b="UNREGISTERED"`（**1 周期读延迟**），**无初始化文件**。默认 `SIZE=8KB, BLOCK_SIZE=64B` 下 3 个例化点：<br>• `cache_rw_data.sv:125`：128b × 512 (`ADDR_WIDTH=9`)，16b 字节使能<br>• `cache_rw_tag.sv:123`：128b × 32 (`ADDR_WIDTH=5`)，16b 字节使能<br>• `cache_rw_dre.sv:114`：32b × 256 (`ADDR_WIDTH-1=8`)，4b 字节使能 | 补全 `FPGA_TYPE_XILINX` 分支（XPM `xpm_memory_sdpram` 或 BMG） |
| Quartus 附属件 | `05_core_test/prj.qsf`、`prj.qpf`、`prj.out.sdc`、`stp1.stp` | 工程约束与 SignalTap II 抓取 | `prj.out.sdc` 含 `altera_reserved_tck`；`stp1.stp` 挂载 `PLL:pll_inst0|c0` | 重建 `.xpr`、XDC 约束与 ILA |

---

## 3. `core_test` 顶层架构与资源依赖

### 3.1 实际编译文件清单（确认未引入 `cache`）
`05_core_test/prj.qsf` 共登记 57 项（55 个 `.sv` + `PLL.qip`/`ram.qip`），其中把 9 个 `rtl/cache/*` 和 6 个未用文件（`dualPortRam.sv`、`config.sv`、`define.sv`、`core_ex_alu_mul_div.sv`、`avl_bus_default_master.sv`、`avl_bus_default_slave.sv`）也挂入了工程。经静态依赖闭包核对，**`core_test` 实际必需的最小文件集为 42 个（40 `.sv` + 2 `.v` IP），明确未引入 `cache`**（均位于 `01_code/fpga/rtl/` 下）：
- **`core_test/` (4)**：`core_test.sv`、`ram/avl_dual_port_ram.sv`、`pll/PLL.v`（待替换）、`ram/ram.v`（待替换）
- **`core/` (23)**：`core.sv`、`core_type.sv`、`core_define.sv`、`core_if.sv`、`core_if_addr_data_shift_buff.sv`、`core_if_generate_access_bus_addr.sv`、`core_if_generate_istr.sv`、`core_id.sv`、`core_id_istr_c2i.sv`、`core_id_istr_dc.sv`、`core_id_istr_alu_dc.sv`、`core_id_reg_file.sv`、`core_id_risk_detct.sv`、`core_ex.sv`、`core_ex_alu.sv`、`core_ex_alu_shift.sv`、`core_ex_br.sv`、`core_ex_bypass.sv`、`core_ma.sv`、`core_ma_lsu.sv`、`core_ma_lsu_generate_addr.sv`、`core_ma_lsu_generate_data.sv`、`core_wb.sv`
- **`bus/` (10)**：`avl_bus_define.sv`、`avl_bus_type.sv`、`avl_bus_interface.sv`、`avl_bus_adapter.sv`、`avl_bus_n2n.sv`、`avl_bus_n21.sv`、`avl_bus_n21_arb.sv`、`avl_bus_12n.sv`、`avl_bus_priority_encoder.sv`、`avl_cmd_t_mux.sv`
- **`fifo/` & `mux/` (3)**：`fifo/fifo_sync.sv`、`fifo/fifo_sync_bypass.sv`、`mux/mux_n21.sv`
- **`peripheral/` (2)**：`gpio.sv`、`uart.sv`

### 3.2 模块端口定义
```systemverilog
// 01_code/fpga/rtl/core_test/core_test.sv:1-6
module core_test (
  input  logic clk,
  input  logic rest,
  inout  wire  gpio_io[31:0],
  output wire  uart_tx
);
```
```systemverilog
// 01_code/fpga/rtl/core/core.sv:1-12
module core(
  input  logic       clk,
  input  logic       rest,
  output logic       csr_read,
  output logic[11:0] csr_read_addr,
  input  logic[31:0] csr_read_data,
  output logic       csr_write,
  output logic[11:0] csr_write_addr,
  output logic[31:0] csr_write_data,
  i_avl_bus.master   avl_m0_istr,
  i_avl_bus.master   avl_m1_data
);
```

### 3.3 时钟域与复位规范
- **系统时钟**：外部输入 `50 MHz` → `PLL.c0` 输出 **`20 MHz`** 驱动全部逻辑（`c1 = 200 MHz` 悬空）。
- **时钟域数量**：**单时钟域**（`pll_c0`；原工程仅 SignalTap 另用板载 `clk` / JTAG 时钟）。
- **复位极性与方式**：**低有效（`!rest`）**。主体为**异步低有效复位**（`always @(posedge clk or negedge rest)`），唯 `core_if_addr_data_shift_buff.sv:24-26` 为**同步低有效复位**（`always @(posedge clk) if(!rest)`）。
  > 注意：`rtl/config/config.sv:20` 定义了 `` `define FPGA_REST_LEVEL_H ``，但**没有任何 RTL 引用该宏**；移植 Zynq 应直接接入低有效同步释放复位（如 `peripheral_aresetn`）。

### 3.4 地址映射表与初始 PC
- **复位初始 PC**：**`0x0000_0000`**（`core.sv:103` `.REST_ADDR(0)` → `core_if.sv:200`）。

| 区域 | 连接路径 | `FIELD_LEN` | 基址 ~ 末址 | 空间大小 | 说明 / 寄存器偏移 |
| --- | --- | :---: | --- | :---: | --- |
| 指令 RAM | `avl_m0_istr` 直连 `ram` Port B（不经总线） | — | `0x0000_0000` ~ `0x0000_FFFF` | 64 KB | 截取 `addr[15:2]`，高位访问会镜像 |
| 数据 RAM | `avl_bus_n2n` Slave 0 → `ram` Port A | 16 | `0x0000_0000` ~ `0x0000_FFFF` | 64 KB | 与指令 RAM 共用同一块 64 KB BRAM |
| GPIO | `avl_bus_n2n` Slave 1 → `gpio_inst0` | 17 | `0x0001_0000` ~ `0x0001_7FFF` | 32 KB | `+0x0` `ODR`、`+0x4` `IDR`、`+0x8` `MODE` |
| UART | `avl_bus_n2n` Slave 2 → `uart_inst0` | 17 | `0x0001_8000` ~ `0x0001_FFFF` | 32 KB | `+0x0` `DIV`、`+0x4` `SR[0]=send_done`、`+0x8` `DR`、`+0xC` `COUNT`（每 bit `DIV+1` 拍，20 MHz 下 `DIV=21` ≈ 909 kbps） |
| 预留 | `avl_bus_n2n` Slave 3（未连接） | 17 | `0x0002_0000` ~ `0x0002_7FFF` | 32 KB | 端口悬空，访问将挂死或读到未知值 |

---

## 4. 指令集支持与软件构建流程（`01_code/asm&c`）

### 4.1 编译参数、链接脚本与扩展支持
- **工具链与参数**：使用 `riscv-none-embed-gcc/ld/objcopy/objdump`。4 个示例的 `Makefile` 均指定 **`-march=rv32i`**（未显式传 `-mabi`，默认 `ilp32`）。`04_流水灯/Makefile` 额外开启 `-ffunction-sections -fdata-sections`、`--gc-sections -u _printf_float`，链接 `libc_nano.a`、`libnosys.a`、`libm.a`、`libgcc.a`。
- **链接脚本（`LinkScript.lds`）**：无 `MEMORY` 分区声明，统一从 `. = 0` 起顺序排布 `.text` → `.rodata` → `.data` → `.bss`（4 字节对齐）；`startup.s` 将栈顶硬编码为 `sp = 0x10000`（64 KB，匹配 `core_test` 片上 RAM；`01_arit_istr/arit_istr_01.s` 为 `0x100000`，仅适用于大 RAM 仿真）。
- **扩展支持结论**：
  - **M 扩展（乘除）**：**不支持**。编译器限定 `rv32i` 并由 `libgcc.a` 软实现；RTL `core_ex_alu_mul_div.sv` 为空壳未例化。
  - **C 扩展（压缩指令）**：**不支持**。虽 `core_if.sv` 预留 `pc+2/4` 指令拼接，但 `core_id_istr_c2i.sv:6` 写死 `32'hFFFFFFFF`。

### 4.2 镜像转换与 FPGA 加载方式
1. `gcc` 编译为 `.o` → `ld -T LinkScript.lds` 生成 `main.elf`。
2. `objcopy -O binary -S main.elf main.bin` 提取裸二进制（`objdump -D` 生成 `main.dis`）。
3. `01_code/asm&c/tool/bin2mif.exe main.bin` 转换为 32b×16384 HEX 格式的 `.mif` 文件（`02_fft`/`04_流水灯` Makefile 已集成）。
4. 手动覆盖 `01_code/fpga/tb/core_test/file/bin.mif`，由 `ram.v:113` `init_file` 在 Quartus 编译期静态固化进 M9K（**无在线下载器**）。
- **Zynq 移植变化**：静态测试可转 `.coe` 初始化 BMG；推荐改由 Zynq ARM PS 通过 `AXI BRAM Controller` 动态写入 `.bin` 后释放 CPU 复位，免重新综合。

---

## 5. Zynq ARM 协同接入点分析

### 5.1 双口 RAM 当前连接方式与 PS 接入方案
`avl_dual_port_ram_inst0` 两个端口**均已占满**：
- **Port A (`avl_s0`)**：接数据总线（经 `avl_bus_n2n` Slave 0，支持读写与字节使能）。
- **Port B (`avl_s1`)**：直连指令总线（`avl_m0_istr`，只读）。

**ARM PS 接入建议**：
- **方案 A（推荐，改动最小）**：在 BRAM Port B（或 Port A）前加归属 MUX，由 PS GPIO / AXI-Lite 的 `cpu_rst_n` 控制——复位期间 PS 经 `AXI BRAM Controller` 独占端口灌装程序或回读结果，释放复位后切回 CPU。
- **方案 B（运行时共享）**：将 `avl_bus_n2n_inst0` 的 `MASTER_NUM` 改为 `2`，PS 经轻量 `AXI-Lite → i_avl_bus` 桥接至 Master 1，与 CPU Data 仲裁共享 Port A 和外设，CPU Instr 仍独占 Port B。

### 5.2 `core` 外部 Avalon 总线信号与握手机制
定义位于 `01_code/fpga/rtl/bus/avl_bus_interface.sv`（注意：**不是** Intel 标准低有效 `waitrequest`，而是自定义**高有效 `request_ready`** 的类 AXI 握手）：
- **Master → Slave**：`address[31:0]`、`byte_en[3:0]`、`read`、`write`、`write_data[31:0]`、`begin_burst_transfer`（恒 `0`）、`burst_count[7:0]`（恒 `0`）、`resp_ready`（IF/MA 均恒为 `1'd1`）。
- **Slave → Master**：`request_ready`（高有效）、`read_data[31:0]`、`read_data_valid`（高有效）。
- **握手时序**：
  - 写事务：在 `write && request_ready` 为高的时钟上升沿受理。
  - 读事务：在 `read && request_ready` 为高的时钟上升沿受理（支持流水化在途读，`core_if` 的 `wait_fifo` 深度为 2）；后续周期 Slave 拉高 `read_data_valid` 输出 `read_data`（BRAM 固定 1 拍延迟）。因 CPU 端 `resp_ready=1`，桥接时无需处理响应背压。

### 5.3 外部暂停 / 单步 / 中断 / 调试接口与插入点
- **现状排查**：`core.sv` 无任何 halt / stall / step / irq / debug 外部端口。
  - `core_if.sv:25` 已有 **`ctr_stop`** 输入（拉高后通过 `if_stop` 冻结 `pc_en` 并停止写 `istr_fifo`），但在 `core.sv:122` 硬接为 `1'd0`。
  - `core_ex.sv:59-62` 预留 `exception_*` 端口，但内部逻辑完全未实现。
  - `core_id_reg_file.sv` 无外部调试读口。
- **最适合插入外部控制信号的位置**：
  1. **干净排空式 Halt（配合 ARM 接管 RAM）**：将 `core_if.ctr_stop` 引出到 `core.sv`，同时在 `core_if.sv:143` 为 `avl_m0.read` 补 `&& !ctr_stop` 抑制新预取；待 `!(fd_valid || de_valid || em_valid || mw_valid) && wait_fifo_empty` 即整核安全静止。
  2. **单步执行 / 流水冻结**：在 `core_id.sv:357` 门控 `fd_ready = de_ready && !risk_detct_insert_nop && !ex_flush_en && !ext_stall`（单步时发 1 拍脉冲放行，同步观察 `fd_pc`/`wb_valid`）；若需连后端一并冻结，可在 `core_wb.sv:27` 门控 `mw_ready`（`mw_ready→em_ready→de_ready→fd_ready` 反压链已贯通，但须确保在途读响应不被丢弃）。
  3. **调试寄存器观测**：引出 `core_if.pc`、`wb_*` 及 `core_id_reg_file`（halt 态复用读口或新增第 3 只读口）到 PS 可读 AXI-Lite 寄存器。

---

## 6. Vivado 移植潜在风险点

### 6.1 Vivado 综合与语法风险清单
| 风险级别 | 问题与位置 | 说明与处理建议 |
| :---: | --- | --- |
| **高（报错）** | `gpio.sv:5` `inout logic io[31:0]` | IEEE 1800 禁止 `inout` 使用 `logic` 变量，Vivado 综合报错；改为 `inout wire [31:0] io`，并将 `core_test.sv:4` 非压缩 `gpio_io[31:0]` 改为 `[31:0]` 便于写 XDC |
| **高（兼容）** | SV `interface` 数组 + `modport`（`core_test.sv:11-12`、`avl_bus_n2n.sv:22-23`、`avl_bus_12n.sv:22`、`avl_bus_n21.sv:12`） | 含 `[0:0]` 单元素接口数组且在 `generate for` 中透传给子模块；需用目标 Vivado 版本验证，且封装进 Zynq Block Design 前必须加纯 Verilog-2001 扁平端口 wrapper |
| **中（顺序/规范）** | `avl_bus_type.sv:30-41` 全局 `parameter` & `package` 编译顺序 | `endpackage` 外定义了 2 个未用 `$unit` Demo 数组，建议删除或移入 `package`；确保 `core_type.sv`、`avl_bus_type.sv` 先于引用文件编译 |
| **中（路径）** | 相对 `` `include `` 与 `bin.mif` 路径 | 17 处 `` `include `` 含 `../define/define.sv`、`../config/config.sv`，须保留目录层级或配 `include_dirs`；RTL **无 `$readmemh`**，仅 `ram.v:113` 含相对 `bin.mif`（随 BMG 替换消除） |
| **中（语法）** | `avl_bus_12n.sv:59, 151` 非压缩 `int` 参数数组切片 | `addr[31 -: ADDR_MAP_TAB_FIELD_LEN[i]]` 若在旧版 Vivado 报错，需改为 packed 数组或常量展开 |
| **中（警告/Bug）** | 异步复位漏项导致 `[Synth 8-5788]` | `core_id.sv:376-408`、`core_ma_lsu.sv:36-47` 在异步复位分支漏复位部分寄存器（实证在 `runme.log` 产生 18 条 `[Synth 8-5788]`）；建议补全复位值 |
| **低~中（缺陷）** | 赋值/位宽/仿真语句问题 | • `core_id.sv:435` 漏写 `else` 致 `de_start_handle` 恒清零；`core_if.sv:163-176` 组合块混用 `<=` 与 `=` 且 3b `next_pc_sel` 赋 4b 常量<br>• `core_ma.sv:36-64`、`avl_dual_port_ram.sv:27-30`、`core_id_reg_file.sv:22-34`、`fifo_sync.sv:74,77`、`uart.sv:84` 在时序块使用阻塞赋值 `=`<br>• `avl_dual_port_ram.sv:11-12` 30b 地址接 14b 端口；`uart.sv:39` `{15'd0, reg_div}` 缺 1 bit<br>• `core_id.sv:496-508` `$display`、`cache_ri.sv` 的 `assert/$error/$stop` 未包 `synthesis translate_off` |
| **无** | Latch 风险 | 实测 Vivado `core` 综合 `Register as Latch = 0`；`gpio.sv`/`uart.sv` 读通道位于时序块内，无 Latch |

### 6.2 `rtl/cpu/cpu.sv` 距离接通 Cache 还差哪些连线
`01_code/fpga/rtl/cpu/cpu.sv` 目前仅为空壳，4 个子模块所有端口均留空 `()`，打通至少需完成以下 6 项：
1. **修 2 处语法错误**：`cpu.sv:10` `core(...)` 缺实例名；`cpu.sv:54` `.avl_m_istr_fast_program_raom()` 拼写错误，须改为匹配 `cpu_biu.sv:11` 的 `.avl_m_istr_fast_mem()`。
2. **连接 `clk`/`rest` 与 `csr_*`**：接通 4 个子模块时钟复位；`core.csr_*` 接 CSR 模块或拉定 `csr_read_data = 32'd0`。
3. **声明并连接内部 `i_avl_bus`**：`core.avl_m0_istr` → `cpu_biu.avl_s_istr`、`core.avl_m1_data` → `cpu_biu.avl_s_data`；`cpu_biu.avl_m_istr_i_cache` → `cache_inst0_istr.avl_s0`、`cpu_biu.avl_m_data_d_cache` → `cache_inst0_data.avl_s0`。
4. **连接外部 4 组主端口**：`cache_inst0_istr.avl_m0` → `avl_m_mem_bus_0`、`cache_inst0_data.avl_m0` → `avl_m_mem_bus_1`、`cpu_biu.avl_m_istr_perip` → `avl_m_per_bus_0`、`cpu_biu.avl_m_data_perip` → `avl_m_per_bus_1`。
5. **处理 Cache 控制口与 BIU 剩余 4 口**：`cache_inst0_istr/data.avl_s1` 译码挂至 `cpu_biu.avl_m_data_ram_reg`（或接 `avl_bus_default_master`）；`avl_m_istr_fast_mem`、`avl_m_istr_debug_rom`、`avl_m_data_fast_io` 接对应模块或 `avl_bus_default_slave`。
6. **对齐地址表与适配 RAM**：`cpu_biu.sv` 默认映射（`0x0000_0000` Cache 2 GB / `0x8000_0000` 外设 1 GB / `0xC000_0000` FastIO / `0xE000_0000` Reg）与 `core_test` 不一致，需同步修改外设基址与链接脚本；并补齐 `dualPortRam.sv` 的 `FPGA_TYPE_XILINX` 实现、核验 `cache_arb`/`cache_ctr` 的 `request_ready` 极性及屏蔽 `cache_ri.sv` 综合断言。
