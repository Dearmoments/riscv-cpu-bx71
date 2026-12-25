// BX71 RV32I subsystem. See docs for the 128 KiB memory map.
// Single master, fixed one-cycle read responses, no bursts or wait states.
module bx71_riscv_subsys #(
  parameter string RAM_INIT_FILE = "bin_init.mem"
)(
  input  wire        clk,
  input  wire        cpu_rst_n,

  // Zynq PS AXI BRAM Controller Port (active when ps_mem_sel == 1)
  input  wire        ps_mem_sel,
  input  wire        ps_bram_en,
  input  wire [3:0]  ps_bram_we,
  input  wire [16:0] ps_bram_addr,
  input  wire [31:0] ps_bram_din,
  output wire [31:0] ps_bram_dout,

  input  wire        clk50,
  output wire [3:0]  hdmi_p, hdmi_n,
  input  wire        uart_rx_pin, rx_push,
  input  wire [7:0]  rx_byte,
  output wire        rx_full,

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
  i_avl_bus slaves[0:2]();
  wire mtip, trap_timer;

  core u_core (
    .clk            (clk),
    .rest           (cpu_rst_n),
    .avl_m0_istr    (avl_bus_istr),
    .avl_m1_data    (avl_bus_data),
    .mtip           (mtip),
    .dbg_trap_timer (trap_timer),
    .csr_read       (),
    .csr_read_addr  (),
    .csr_read_data  (32'd0),
    .csr_write      (),
    .csr_write_addr (),
    .csr_write_data (),
    .dbg_pc         (dbg_pc)
  );

  bx71_avl_dual_port_ram #(
    .DEPTH     (32768),
    .INIT_FILE (RAM_INIT_FILE)
  ) u_ram (
    .clk          (clk),
    .rest         (cpu_rst_n),
    .avl_s0       (slaves[0]),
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
    .avl_s0   (slaves[1]),
    .io       (gpio_io_bus),
    .dbg_odr  (dbg_gpio_odr),
    .dbg_mode (dbg_gpio_mode)
  );

  uart u_uart (
    .clk           (clk),
    .rest          (cpu_rst_n),
    .avl_s0        (slaves[2]),
    .rx            (uart_rx_pin),
    .rx_push       (rx_push),
    .rx_byte       (rx_byte),
    .rx_full       (rx_full),
    .tx            (uart_tx_pin),
    .tx_byte_valid (uart_tx_byte_valid),
    .tx_byte       (uart_tx_byte)
  );

  // RAM occupies 0x00000..0x1ffff. The old low GPIO / UART addresses
  // are now RAM. Select the slave once and register the return mux index.
  wire [31:0] addr = avl_bus_data.address;
  wire [4:0] sel;
  assign sel[0] = addr[31:17] == 0;
  assign sel[1] = addr[31:4]  == 28'h0003000;
  assign sel[2] = addr[31:4]  == 28'h0003800;
  assign sel[3] = addr[31:14] == 18'h8;
  assign sel[4] = addr[31:5]  == 27'h1200;
  wire rd = cpu_rst_n && avl_bus_data.read;
  wire wr = cpu_rst_n && avl_bus_data.write;
  wire [31:0] wdata = avl_bus_data.write_data;
  assign avl_bus_data.request_ready = cpu_rst_n;
  for (genvar i = 0; i < 3; i++) begin : bus
    assign slaves[i].address = addr;
    assign slaves[i].byte_en = avl_bus_data.byte_en;
    assign slaves[i].read = rd && sel[i];
    assign slaves[i].write = wr && sel[i];
    assign slaves[i].write_data = wdata;
    assign slaves[i].begin_burst_transfer = 1'b0;
    assign slaves[i].burst_count = 0;
    assign slaves[i].resp_ready = 1'b1;
  end

  wire [31:0] video_data, timer_data;
  hdmi_text_console u_video (
    .clk(clk), .reset_n(cpu_rst_n), .clk50(clk50),
    .addr(addr[13:0]), .wr(wr && sel[3]), .rd(rd && sel[3]),
    .wdata(wdata), .rdata(video_data), .hdmi_p(hdmi_p), .hdmi_n(hdmi_n)
  );

  bx71_clint u_clint (
    .clk(clk), .reset_n(cpu_rst_n), .addr(addr[4:2]),
    .wr(wr && sel[4]), .wdata(wdata), .rdata(timer_data),
    .mtip(mtip), .trap_timer(trap_timer)
  );

  logic [4:0] selected;
  always_ff @(posedge clk) begin
    selected <= sel;
    avl_bus_data.read_data_valid <= rd;
  end
  // Unmapped reads complete with zero, avoiding a stuck load.
  assign avl_bus_data.read_data =
      ({32{selected[0]}} & slaves[0].read_data) |
      ({32{selected[1]}} & slaves[1].read_data) |
      ({32{selected[2]}} & slaves[2].read_data) |
      ({32{selected[3]}} & video_data) |
      ({32{selected[4]}} & timer_data);
endmodule
