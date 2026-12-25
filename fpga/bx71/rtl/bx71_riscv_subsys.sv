// =============================================================================
// BX71 RV32I Subsystem (Flat Verilog-compatible Ports wrapping SV Core + Bus)
// Memory Map (identical to core_test.sv):
//   0x0000_0000 .. 0x0000_FFFF : 64 KB Unified RAM (Port B=Instr, Port A=Data/PS)
//   0x0001_0000 .. 0x0001_7FFF : 32-bit GPIO (ODR=+0x0, IDR=+0x4, MODE=+0x8)
//   0x0001_8000 .. 0x0001_FFFF : UART TX (DIV=+0x0, SR=+0x4, DR=+0x8, CNT=+0xC)
// =============================================================================
module bx71_riscv_subsys #(
  parameter string RAM_INIT_FILE = "bin_init.mem"
)(
  input  wire        clk,
  input  wire        cpu_rst_n,

  // Zynq PS AXI BRAM Controller Port (active when ps_mem_sel == 1)
  input  wire        ps_mem_sel,
  input  wire        ps_bram_en,
  input  wire [3:0]  ps_bram_we,
  input  wire [15:0] ps_bram_addr,
  input  wire [31:0] ps_bram_din,
  output wire [31:0] ps_bram_dout,

  // Physical UART TX + Byte Capture Tap (zero-loss printf capture for Zynq PS)
  output wire        uart_tx_pin,
  output wire        uart_tx_byte_valid,
  output wire [7:0]  uart_tx_byte,

  // Physical GPIO[3:0] + Debug/PS Input Override
  inout  wire [3:0]  gpio_ext_io,
  input  wire [31:0] ps_gpio_in,
  output wire [31:0] dbg_gpio_odr,
  output wire [31:0] dbg_gpio_mode,
  output wire [31:0] dbg_pc
);

  i_avl_bus avl_bus_istr();
  i_avl_bus avl_bus_data();
  i_avl_bus avl_bus_data_bus_in[0:0]();
  i_avl_bus avl_bus_data_bus_out[3:0]();

  // Unused Slave 3 tie-off so stray accesses never hang or leave floating nets
  assign avl_bus_data_bus_out[3].request_ready   = 1'b1;
  assign avl_bus_data_bus_out[3].read_data       = 32'hDEAD_BEEF;
  assign avl_bus_data_bus_out[3].read_data_valid = 1'b0;

  core u_core (
    .clk            (clk),
    .rest           (cpu_rst_n),
    .avl_m0_istr    (avl_bus_istr),
    .avl_m1_data    (avl_bus_data),
    .csr_read       (),
    .csr_read_addr  (),
    .csr_read_data  (32'd0),
    .csr_write      (),
    .csr_write_addr (),
    .csr_write_data (),
    .dbg_pc         (dbg_pc)
  );

  bx71_avl_dual_port_ram #(
    .DEPTH     (16384),
    .INIT_FILE (RAM_INIT_FILE)
  ) u_ram (
    .clk          (clk),
    .rest         (cpu_rst_n),
    .avl_s0       (avl_bus_data_bus_out[0]),
    .avl_s1       (avl_bus_istr),
    .ps_mem_sel   (ps_mem_sel),
    .ps_bram_en   (ps_bram_en),
    .ps_bram_we   (ps_bram_we),
    .ps_bram_addr (ps_bram_addr),
    .ps_bram_din  (ps_bram_din),
    .ps_bram_dout (ps_bram_dout)
  );

  // Split GPIO[3:0] to physical board pins; GPIO[31:4] cleanly driven when in input mode
  wire [31:0] gpio_io_bus;
  genvar gi;
  generate
    for (gi = 0; gi < 4; gi = gi + 1) begin : gen_gpio_ext
      assign gpio_ext_io[gi] = dbg_gpio_mode[gi] ? dbg_gpio_odr[gi] : 1'bz;
      assign gpio_io_bus[gi] = dbg_gpio_mode[gi] ? 1'bz             : gpio_ext_io[gi];
    end
    for (gi = 4; gi < 32; gi = gi + 1) begin : gen_gpio_int
      assign gpio_io_bus[gi] = dbg_gpio_mode[gi] ? 1'bz : ps_gpio_in[gi];
    end
  endgenerate

  gpio u_gpio (
    .clk      (clk),
    .rest     (cpu_rst_n),
    .avl_s0   (avl_bus_data_bus_out[1]),
    .io       (gpio_io_bus),
    .dbg_odr  (dbg_gpio_odr),
    .dbg_mode (dbg_gpio_mode)
  );

  uart u_uart (
    .clk           (clk),
    .rest          (cpu_rst_n),
    .avl_s0        (avl_bus_data_bus_out[2]),
    .rx            (1'b1),
    .tx            (uart_tx_pin),
    .tx_byte_valid (uart_tx_byte_valid),
    .tx_byte       (uart_tx_byte)
  );

  localparam int AVL_BUS_DATA_BUS_ADDR_MAP_TAB_FIELD_LEN[0:31] = '{
    16,17,17,17, 0, 0, 0, 0,
     0, 0, 0, 0, 0, 0, 0, 0,
     0, 0, 0, 0, 0, 0, 0, 0,
     0, 0, 0, 0, 0, 0, 0, 0
  };
  localparam int AVL_BUS_DATA_BUS_ADDR_MAP_TAB_ADDR_BLOCK[0:31] = '{
    32'h00000000,32'h00010000,32'h00018000,32'h00020000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,
    32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,
    32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,
    32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000,32'h00000000
  };

  avl_bus_adapter u_avl_adapter (
    .avl_in  (avl_bus_data),
    .avl_out (avl_bus_data_bus_in[0])
  );

  avl_bus_n2n #(
    .MASTER_NUM                  (1),
    .SLAVE_NUM                   (4),
    .ARB_METHOD                  (0),
    .BUS_N21_SEL_FIFO_DEPTH      (2),
    .BUS_N21_RES_DATA_FIFO_DEPTH (0),
    .BUS_12N_SEL_FIFO_DEPTH      (2),
    .ADDR_MAP_TAB_FIELD_LEN      (AVL_BUS_DATA_BUS_ADDR_MAP_TAB_FIELD_LEN),
    .ADDR_MAP_TAB_ADDR_BLOCK     (AVL_BUS_DATA_BUS_ADDR_MAP_TAB_ADDR_BLOCK)
  ) u_avl_bus (
    .clk     (clk),
    .rest    (cpu_rst_n),
    .avl_in  (avl_bus_data_bus_in),
    .avl_out (avl_bus_data_bus_out)
  );

endmodule
