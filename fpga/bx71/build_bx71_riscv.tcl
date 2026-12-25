# ==============================================================================
# Build BX71 (XC7Z010-1CLG400) Vivado 2024.2 Zynq + RV32I Hybrid SoC
# ==============================================================================
set script_dir [file dirname [file normalize [info script]]]
set repo_dir   [file normalize "$script_dir/../.."]
set rtl_dir    "$repo_dir/fpga/rtl"
set bx71_dir   "$repo_dir/fpga/bx71"
set proj_dir   "$bx71_dir/vivado_proj"
set out_dir    "$bx71_dir/out"
if {[info exists ::env(BX71_WORK)]} {
    set proj_dir "$::env(BX71_WORK)/proj"
    set out_dir "$::env(BX71_WORK)/out"
}
file mkdir $out_dir

create_project bx71_riscv_soc $proj_dir -part xc7z010clg400-1 -force

# ------------------------------------------------------------------------------
# 1. Create Zynq PS7 + AXI BRAM Controller + AXI-Lite Control Block Design
# ------------------------------------------------------------------------------
create_bd_design "bx71_riscv_bd"

set ps7 [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 processing_system7_0]
set_property -dict [list \
    CONFIG.PCW_CRYSTAL_PERIPHERAL_FREQMHZ {33.333333} \
    CONFIG.PCW_APU_PERIPHERAL_FREQMHZ {666.666666} \
    CONFIG.PCW_PRESET_BANK0_VOLTAGE {LVCMOS 3.3V} \
    CONFIG.PCW_PRESET_BANK1_VOLTAGE {LVCMOS 3.3V} \
    CONFIG.PCW_UIPARAM_DDR_ENABLE {1} \
    CONFIG.PCW_UIPARAM_DDR_MEMORY_TYPE {DDR 3} \
    CONFIG.PCW_UIPARAM_DDR_BUS_WIDTH {16 Bit} \
    CONFIG.PCW_UIPARAM_DDR_PARTNO {MT41K256M16 RE-125} \
    CONFIG.PCW_UIPARAM_DDR_DRAM_WIDTH {16 Bits} \
    CONFIG.PCW_UIPARAM_DDR_DEVICE_CAPACITY {4096 MBits} \
    CONFIG.PCW_UIPARAM_DDR_SPEED_BIN {DDR3_1066F} \
    CONFIG.PCW_QSPI_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_QSPI_QSPI_IO {MIO 1 .. 6} \
    CONFIG.PCW_QSPI_GRP_SINGLE_SS_ENABLE {1} \
    CONFIG.PCW_QSPI_GRP_SINGLE_SS_IO {MIO 1 .. 6} \
    CONFIG.PCW_QSPI_PERIPHERAL_FREQMHZ {200} \
    CONFIG.PCW_USB0_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_USB0_USB0_IO {MIO 28 .. 39} \
    CONFIG.PCW_USB0_RESET_ENABLE {1} \
    CONFIG.PCW_USB0_RESET_IO {MIO 46} \
    CONFIG.PCW_SD0_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_SD0_SD0_IO {MIO 40 .. 45} \
    CONFIG.PCW_UART1_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_UART1_UART1_IO {MIO 48 .. 49} \
    CONFIG.PCW_UART1_BAUD_RATE {115200} \
    CONFIG.PCW_GPIO_MIO_GPIO_ENABLE {1} \
    CONFIG.PCW_GPIO_MIO_GPIO_IO {MIO} \
    CONFIG.PCW_USE_M_AXI_GP0 {1} \
    CONFIG.PCW_EN_CLK0_PORT {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {50} \
    CONFIG.PCW_EN_RST0_PORT {1} \
] $ps7

set rst [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_ps7_50M]
set axi_ic [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 axi_ic_0]
set_property -dict [list CONFIG.NUM_MI {2} CONFIG.NUM_SI {1}] $axi_ic

set bram_ctrl [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_bram_ctrl:4.1 axi_bram_ctrl_0]
set_property -dict [list \
    CONFIG.SINGLE_PORT_BRAM {1} \
    CONFIG.DATA_WIDTH {32} \
    CONFIG.PROTOCOL {AXI4} \
    CONFIG.READ_LATENCY {1} \
    CONFIG.ECC_TYPE {0} \
] $bram_ctrl

# External interfaces: DDR, FIXED_IO, BRAM_PORTA_0, M01_AXI_0 (AXI4-Lite)
make_bd_intf_pins_external [get_bd_intf_pins processing_system7_0/DDR]
make_bd_intf_pins_external [get_bd_intf_pins processing_system7_0/FIXED_IO]
make_bd_intf_pins_external [get_bd_intf_pins axi_bram_ctrl_0/BRAM_PORTA]
set_property name DDR          [get_bd_intf_ports DDR_0]
set_property name FIXED_IO     [get_bd_intf_ports FIXED_IO_0]

set m01_port [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:aximm_rtl:1.0 M01_AXI_0]
set_property -dict [list \
    CONFIG.PROTOCOL {AXI4LITE} \
    CONFIG.ADDR_WIDTH {32} \
    CONFIG.DATA_WIDTH {32} \
    CONFIG.FREQ_HZ {50000000} \
] $m01_port

# External clock & reset ports
set clk_port [create_bd_port -dir O -type clk SYS_CLK_0]
set_property CONFIG.ASSOCIATED_BUSIF {M01_AXI_0} $clk_port
set rst_port [create_bd_port -dir O -type rst SYS_RSTN_0]

# Connections
connect_bd_net [get_bd_pins processing_system7_0/FCLK_CLK0] \
    [get_bd_pins processing_system7_0/M_AXI_GP0_ACLK] \
    [get_bd_pins rst_ps7_50M/slowest_sync_clk] \
    [get_bd_pins axi_ic_0/ACLK] \
    [get_bd_pins axi_ic_0/S00_ACLK] \
    [get_bd_pins axi_ic_0/M00_ACLK] \
    [get_bd_pins axi_ic_0/M01_ACLK] \
    [get_bd_pins axi_bram_ctrl_0/s_axi_aclk] \
    $clk_port

connect_bd_net [get_bd_pins processing_system7_0/FCLK_RESET0_N] \
    [get_bd_pins rst_ps7_50M/ext_reset_in]

connect_bd_net [get_bd_pins rst_ps7_50M/interconnect_aresetn] \
    [get_bd_pins axi_ic_0/ARESETN]

connect_bd_net [get_bd_pins rst_ps7_50M/peripheral_aresetn] \
    [get_bd_pins axi_ic_0/S00_ARESETN] \
    [get_bd_pins axi_ic_0/M00_ARESETN] \
    [get_bd_pins axi_ic_0/M01_ARESETN] \
    [get_bd_pins axi_bram_ctrl_0/s_axi_aresetn] \
    $rst_port

connect_bd_intf_net [get_bd_intf_pins processing_system7_0/M_AXI_GP0] [get_bd_intf_pins axi_ic_0/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins axi_ic_0/M00_AXI] [get_bd_intf_pins axi_bram_ctrl_0/S_AXI]
connect_bd_intf_net [get_bd_intf_pins axi_ic_0/M01_AXI] $m01_port

# Assign addresses: 128 KB BRAM @ 0x4000_0000, 4 KB Control/Debug @ 0x43C0_0000
assign_bd_address -offset 0x40000000 -range 0x00020000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs axi_bram_ctrl_0/S_AXI/Mem0]
assign_bd_address -offset 0x43C00000 -range 0x00001000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs M01_AXI_0/Reg]

validate_bd_design
save_bd_design
generate_target all [get_files bx71_riscv_bd.bd]

# ------------------------------------------------------------------------------
# 2. Add Clean Core RV32I RTL, BX71 Wrappers, Memory Init & Constraints
# ------------------------------------------------------------------------------
set sv_files [list \
    "$rtl_dir/define/define.sv" \
    "$rtl_dir/config/config.sv" \
    "$rtl_dir/bus/avl_bus_define.sv" \
    "$rtl_dir/bus/avl_bus_type.sv" \
    "$rtl_dir/bus/avl_bus_interface.sv" \
    "$rtl_dir/bus/avl_bus_adapter.sv" \
    "$rtl_dir/bus/avl_cmd_t_mux.sv" \
    "$rtl_dir/bus/avl_bus_priority_encoder.sv" \
    "$rtl_dir/bus/avl_bus_n21_arb.sv" \
    "$rtl_dir/bus/avl_bus_n21.sv" \
    "$rtl_dir/bus/avl_bus_12n.sv" \
    "$rtl_dir/bus/avl_bus_n2n.sv" \
    "$rtl_dir/fifo/fifo_sync.sv" \
    "$rtl_dir/fifo/fifo_sync_bypass.sv" \
    "$rtl_dir/mux/mux_n21.sv" \
    "$rtl_dir/core/core_define.sv" \
    "$rtl_dir/core/core_type.sv" \
    "$rtl_dir/core/core_if_addr_data_shift_buff.sv" \
    "$rtl_dir/core/core_if_generate_access_bus_addr.sv" \
    "$rtl_dir/core/core_if_generate_istr.sv" \
    "$rtl_dir/core/core_if.sv" \
    "$rtl_dir/core/core_id_istr_c2i.sv" \
    "$rtl_dir/core/core_id_istr_dc.sv" \
    "$rtl_dir/core/core_id_istr_alu_dc.sv" \
    "$rtl_dir/core/core_id_reg_file.sv" \
    "$rtl_dir/core/core_id_risk_detct.sv" \
    "$rtl_dir/core/core_id.sv" \
    "$rtl_dir/core/core_ex_alu_shift.sv" \
    "$rtl_dir/core/core_ex_alu.sv" \
    "$rtl_dir/core/core_ex_br.sv" \
    "$rtl_dir/core/core_ex_bypass.sv" \
    "$rtl_dir/core/core_ex.sv" \
    "$rtl_dir/core/core_ma_lsu_generate_addr.sv" \
    "$rtl_dir/core/core_ma_lsu_generate_data.sv" \
    "$rtl_dir/core/core_ma_lsu.sv" \
    "$rtl_dir/core/core_ma.sv" \
    "$rtl_dir/core/core_wb.sv" \
    "$rtl_dir/core/core_csr.sv" \
    "$rtl_dir/core/core.sv" \
    "$rtl_dir/peripheral/gpio.sv" \
    "$rtl_dir/peripheral/uart.sv" \
    "$bx71_dir/rtl/bx71_avl_dual_port_ram.sv" \
    "$bx71_dir/rtl/bx71_clint.sv" \
    "$bx71_dir/rtl/hdmi_text_console.sv" \
    "$bx71_dir/rtl/bx71_riscv_subsys.sv" \
]

add_files -norecurse $sv_files
add_files -norecurse [list \
    "$bx71_dir/rtl/bx71_riscv_ctrl_axi.v" \
    "$bx71_dir/rtl/bx71_riscv_top.v" \
    "$bx71_dir/mem/hdmi_font.mem" \
]
add_files -fileset constrs_1 -norecurse "$bx71_dir/xdc/bx71_riscv.xdc"

add_files -fileset constrs_1 -norecurse "$bx71_dir/xdc/hdmi.xdc"
set_property include_dirs [list "$rtl_dir/core" "$rtl_dir/bus" "$rtl_dir/define" "$rtl_dir/config"] [current_fileset]
set_property top bx71_riscv_top [current_fileset]
update_compile_order -fileset sources_1

# ------------------------------------------------------------------------------
# 3. Synthesize, Implement, Write Bitstream & Export XSA
# ------------------------------------------------------------------------------
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    error "Synthesis failed!"
}

set_property strategy Performance_Explore [get_runs impl_1]
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    error "Implementation / bitstream failed!"
}

write_hw_platform -fixed -include_bit -force -file "$out_dir/bx71_riscv_soc.xsa"
file copy -force "$proj_dir/bx71_riscv_soc.runs/impl_1/bx71_riscv_top.bit" "$out_dir/bx71_riscv_soc.bit"

open_run impl_1
report_utilization -file "$out_dir/utilization.rpt"
report_timing_summary -file "$out_dir/timing.rpt"
report_drc -file "$out_dir/drc.rpt"
report_clock_interaction -file "$out_dir/clocks.rpt"
foreach corner {max min} {
    if {[get_property SLACK [get_timing_paths -delay_type $corner -max_paths 1]] < 0} {
        error "Timing failed ($corner). Check timing.rpt before programming."
    }
}
puts "=== BX71 RISC-V SOC BUILD COMPLETE ==="
