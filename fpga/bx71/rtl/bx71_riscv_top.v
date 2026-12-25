`timescale 1ns / 1ps
// =============================================================================
// BX71 (XC7Z010-1CLG400) Top-Level: Zynq PS7 + RV32I 5-Stage Pipelined CPU SoC
//   - 50 MHz CPU + AXI via FCLK0. Independent video domain from U18.
//   - 0x4000_0000 .. 0x4001_FFFF : 128 KB RV32I RAM (PS R/W when cpu_run==0)
//   - 0x43C0_0000 .. 0x43C0_0FFF : Control, Debug & 1024B UART TX Capture FIFO
// =============================================================================
module bx71_riscv_top (
  inout  wire [14:0] DDR_addr,
  inout  wire [2:0]  DDR_ba,
  inout  wire        DDR_cas_n,
  inout  wire        DDR_ck_n,
  inout  wire        DDR_ck_p,
  inout  wire        DDR_cke,
  inout  wire        DDR_cs_n,
  inout  wire [3:0]  DDR_dm,
  inout  wire [31:0] DDR_dq,
  inout  wire [3:0]  DDR_dqs_n,
  inout  wire [3:0]  DDR_dqs_p,
  inout  wire        DDR_odt,
  inout  wire        DDR_ras_n,
  inout  wire        DDR_reset_n,
  inout  wire        DDR_we_n,

  inout  wire        FIXED_IO_ddr_vrn,
  inout  wire        FIXED_IO_ddr_vrp,
  inout  wire [53:0] FIXED_IO_mio,
  inout  wire        FIXED_IO_ps_clk,
  inout  wire        FIXED_IO_ps_porb,
  inout  wire        FIXED_IO_ps_srstb,

  // BX71 Board Peripherals (Bank 34, fixed 3.3V)
  input  wire        clk50,
  output wire [3:0]  hdmi_p, hdmi_n,
  input  wire        RISCV_UART_RX,
  output wire        FPGA_LED0,      // D9 Green (T10)
  input  wire        FPGA_KEY0,      // S3 Button (T19, active-low)
  output wire        RISCV_UART_TX,  // GPIO1_0 (P15)
  inout  wire [3:0]  RISCV_GPIO      // GPIO1_1..4 (P14, N17, P16, R18)
);

  // Clock & Reset from Zynq PS7 BD (50 MHz)
  wire        sys_clk;
  wire [0:0]  sys_rst_n;

  // AXI BRAM Controller Port A -> 128 KB RV32I RAM
  wire [16:0] ps_bram_addr;
  wire        ps_bram_clk;
  wire [31:0] ps_bram_din;
  wire [31:0] ps_bram_dout;
  wire        ps_bram_en;
  wire        ps_bram_rst;
  wire [3:0]  ps_bram_we;

  // AXI4-Lite Control/Debug Port (0x43C0_0000)
  wire [31:0] m_axil_awaddr;
  wire [2:0]  m_axil_awprot;
  wire        m_axil_awvalid;
  wire        m_axil_awready;
  wire [31:0] m_axil_wdata;
  wire [3:0]  m_axil_wstrb;
  wire        m_axil_wvalid;
  wire        m_axil_wready;
  wire [1:0]  m_axil_bresp;
  wire        m_axil_bvalid;
  wire        m_axil_bready;
  wire [31:0] m_axil_araddr;
  wire [2:0]  m_axil_arprot;
  wire        m_axil_arvalid;
  wire        m_axil_arready;
  wire [31:0] m_axil_rdata;
  wire [1:0]  m_axil_rresp;
  wire        m_axil_rvalid;
  wire        m_axil_rready;

  // RISC-V Control & Telemetry wires
  wire        cpu_run;
  wire        cpu_rst_n = sys_rst_n[0] & cpu_run;
  wire        ps_mem_sel = ~cpu_run;
  wire [31:0] ps_gpio_in;
  wire        uart_tx_byte_valid;
  wire [7:0]  uart_tx_byte;
  wire [31:0] dbg_gpio_odr;
  wire [31:0] dbg_gpio_mode;
  wire [31:0] dbg_pc;
  wire [31:0] uart_tx_total;

  wire rx_push, rx_full;
  wire [7:0] rx_byte;
  // D9 follows GPIO bit 0, independent of the volume of serial traffic.
  assign FPGA_LED0 = cpu_run & dbg_gpio_odr[0];

  bx71_riscv_bd u_bd (
    .DDR_addr               (DDR_addr),
    .DDR_ba                 (DDR_ba),
    .DDR_cas_n              (DDR_cas_n),
    .DDR_ck_n               (DDR_ck_n),
    .DDR_ck_p               (DDR_ck_p),
    .DDR_cke                (DDR_cke),
    .DDR_cs_n               (DDR_cs_n),
    .DDR_dm                 (DDR_dm),
    .DDR_dq                 (DDR_dq),
    .DDR_dqs_n              (DDR_dqs_n),
    .DDR_dqs_p              (DDR_dqs_p),
    .DDR_odt                (DDR_odt),
    .DDR_ras_n              (DDR_ras_n),
    .DDR_reset_n            (DDR_reset_n),
    .DDR_we_n               (DDR_we_n),
    .FIXED_IO_ddr_vrn       (FIXED_IO_ddr_vrn),
    .FIXED_IO_ddr_vrp       (FIXED_IO_ddr_vrp),
    .FIXED_IO_mio           (FIXED_IO_mio),
    .FIXED_IO_ps_clk        (FIXED_IO_ps_clk),
    .FIXED_IO_ps_porb       (FIXED_IO_ps_porb),
    .FIXED_IO_ps_srstb      (FIXED_IO_ps_srstb),

    .SYS_CLK_0              (sys_clk),
    .SYS_RSTN_0             (sys_rst_n),

    .BRAM_PORTA_0_addr      (ps_bram_addr),
    .BRAM_PORTA_0_clk       (ps_bram_clk),
    .BRAM_PORTA_0_din       (ps_bram_din),
    .BRAM_PORTA_0_dout      (ps_bram_dout),
    .BRAM_PORTA_0_en        (ps_bram_en),
    .BRAM_PORTA_0_rst       (ps_bram_rst),
    .BRAM_PORTA_0_we        (ps_bram_we),

    .M01_AXI_0_awaddr       (m_axil_awaddr),
    .M01_AXI_0_awprot       (m_axil_awprot),
    .M01_AXI_0_awvalid      (m_axil_awvalid),
    .M01_AXI_0_awready      (m_axil_awready),
    .M01_AXI_0_wdata        (m_axil_wdata),
    .M01_AXI_0_wstrb        (m_axil_wstrb),
    .M01_AXI_0_wvalid       (m_axil_wvalid),
    .M01_AXI_0_wready       (m_axil_wready),
    .M01_AXI_0_bresp        (m_axil_bresp),
    .M01_AXI_0_bvalid       (m_axil_bvalid),
    .M01_AXI_0_bready       (m_axil_bready),
    .M01_AXI_0_araddr       (m_axil_araddr),
    .M01_AXI_0_arprot       (m_axil_arprot),
    .M01_AXI_0_arvalid      (m_axil_arvalid),
    .M01_AXI_0_arready      (m_axil_arready),
    .M01_AXI_0_rdata        (m_axil_rdata),
    .M01_AXI_0_rresp        (m_axil_rresp),
    .M01_AXI_0_rvalid       (m_axil_rvalid),
    .M01_AXI_0_rready       (m_axil_rready)
  );

  bx71_riscv_ctrl_axi u_ctrl (
    .S_AXI_ACLK         (sys_clk),
    .S_AXI_ARESETN      (sys_rst_n[0]),
    .S_AXI_AWADDR       (m_axil_awaddr[11:0]),
    .S_AXI_AWPROT       (m_axil_awprot),
    .S_AXI_AWVALID      (m_axil_awvalid),
    .S_AXI_AWREADY      (m_axil_awready),
    .S_AXI_WDATA        (m_axil_wdata),
    .S_AXI_WSTRB        (m_axil_wstrb),
    .S_AXI_WVALID       (m_axil_wvalid),
    .S_AXI_WREADY       (m_axil_wready),
    .S_AXI_BRESP        (m_axil_bresp),
    .S_AXI_BVALID       (m_axil_bvalid),
    .S_AXI_BREADY       (m_axil_bready),
    .S_AXI_ARADDR       (m_axil_araddr[11:0]),
    .S_AXI_ARPROT       (m_axil_arprot),
    .S_AXI_ARVALID      (m_axil_arvalid),
    .S_AXI_ARREADY      (m_axil_arready),
    .S_AXI_RDATA        (m_axil_rdata),
    .S_AXI_RRESP        (m_axil_rresp),
    .S_AXI_RVALID       (m_axil_rvalid),
    .S_AXI_RREADY       (m_axil_rready),
    .cpu_run            (cpu_run),
    .ps_gpio_in         (ps_gpio_in),
    .fpga_key0_n        (FPGA_KEY0),
    .rx_byte            (rx_byte),
    .rx_push            (rx_push),
    .rx_full            (rx_full),
    .uart_tx_byte_valid (uart_tx_byte_valid),
    .uart_tx_byte       (uart_tx_byte),
    .dbg_gpio_odr       (dbg_gpio_odr),
    .dbg_gpio_mode      (dbg_gpio_mode),
    .dbg_pc             (dbg_pc),
    .uart_tx_total      (uart_tx_total)
  );

  bx71_riscv_subsys #(
    .RAM_INIT_FILE ("none")  // AXI loads firmware while CPU reset is asserted
  ) u_riscv (
    .clk                (sys_clk),
    .cpu_rst_n          (cpu_rst_n),
    .ps_mem_sel         (ps_mem_sel),
    .ps_bram_en         (ps_bram_en),
    .ps_bram_we         (ps_bram_we),
    .ps_bram_addr       (ps_bram_addr),
    .ps_bram_din        (ps_bram_din),
    .ps_bram_dout       (ps_bram_dout),
    .clk50              (clk50),
    .hdmi_p             (hdmi_p),
    .hdmi_n             (hdmi_n),
    .uart_rx_pin        (RISCV_UART_RX),
    .uart_tx_pin        (RISCV_UART_TX),
    .rx_byte            (rx_byte),
    .rx_push            (rx_push),
    .rx_full            (rx_full),
    .uart_tx_byte_valid (uart_tx_byte_valid),
    .uart_tx_byte       (uart_tx_byte),
    .gpio_ext_io        (RISCV_GPIO),
    .ps_gpio_in         (ps_gpio_in),
    .dbg_gpio_odr       (dbg_gpio_odr),
    .dbg_gpio_mode      (dbg_gpio_mode),
    .dbg_pc             (dbg_pc)
  );

endmodule
