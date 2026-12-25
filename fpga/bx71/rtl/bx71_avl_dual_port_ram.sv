// =============================================================================
// BX71 Xilinx 7-Series 64KB True Dual-Port RAM with Zynq PS Hot-Loader MUX
// Replaces Altera altsyncram (ram.v) + avl_dual_port_ram.sv
//   - 16,384 x 32-bit = 64 KB (16 x RAMB36E1 on XC7Z010)
//   - 1-cycle read latency (matches Altera outdata_reg="UNREGISTERED")
//   - 4-bit byte-write enable, Write-First mode
//   - When ps_mem_sel == 1 (RISC-V held in reset), Port A connects to Zynq PS
//     AXI BRAM Controller (0x4000_0000 .. 0x4000_FFFF) for 0.1s binary reload!
// =============================================================================
module bx71_avl_dual_port_ram #(
  parameter int    DEPTH     = 16384,          // 16384 words = 64 KB
  parameter string INIT_FILE = "bin_init.mem"
)(
  input  logic        clk,
  input  logic        rest,
  // RISC-V Data Bus (Port A when ps_mem_sel == 0)
  i_avl_bus.slave     avl_s0,
  // RISC-V Instruction Bus (Port B)
  i_avl_bus.slave     avl_s1,
  // Zynq PS AXI BRAM Controller Port (Port A when ps_mem_sel == 1)
  input  logic        ps_mem_sel,
  input  logic        ps_bram_en,
  input  logic [3:0]  ps_bram_we,
  input  logic [15:0] ps_bram_addr,
  input  logic [31:0] ps_bram_din,
  output logic [31:0] ps_bram_dout
);

  localparam int ADDR_W = $clog2(DEPTH); // 14 for 16384 words

  // Port A mux between Zynq PS AXI BRAM Controller and RISC-V Data Bus
  logic              porta_en;
  logic [3:0]        porta_we;
  logic [ADDR_W-1:0] porta_addr;
  logic [31:0]       porta_din;
  logic [31:0]       porta_dout;

  assign porta_en   = ps_mem_sel ? ps_bram_en                    : (avl_s0.read | avl_s0.write);
  assign porta_we   = ps_mem_sel ? ps_bram_we                    : (avl_s0.write ? avl_s0.byte_en : 4'b0000);
  assign porta_addr = ps_mem_sel ? ps_bram_addr[ADDR_W+1:2]      : avl_s0.address[ADDR_W+1:2];
  assign porta_din  = ps_mem_sel ? ps_bram_din                   : avl_s0.write_data;

  // Port B dedicated to RISC-V Instruction Fetch
  logic              portb_en;
  logic [3:0]        portb_we;
  logic [ADDR_W-1:0] portb_addr;
  logic [31:0]       portb_din;
  logic [31:0]       portb_dout;

  assign portb_en   = (~ps_mem_sel) & (avl_s1.read | avl_s1.write);
  assign portb_we   = (~ps_mem_sel && avl_s1.write) ? avl_s1.byte_en : 4'b0000;
  assign portb_addr = avl_s1.address[ADDR_W+1:2];
  assign portb_din  = avl_s1.write_data;

  // Xilinx Parameterized Macro True Dual-Port Block RAM
  xpm_memory_tdpram #(
    .ADDR_WIDTH_A            (ADDR_W),
    .ADDR_WIDTH_B            (ADDR_W),
    .AUTO_SLEEP_TIME         (0),
    .BYTE_WRITE_WIDTH_A      (8),
    .BYTE_WRITE_WIDTH_B      (8),
    .CASCADE_HEIGHT          (0),
    .CLOCKING_MODE           ("common_clock"),
    .ECC_MODE                ("no_ecc"),
    .MEMORY_INIT_FILE        (INIT_FILE),
    .MEMORY_INIT_PARAM       (""),
    .MEMORY_OPTIMIZATION     ("true"),
    .MEMORY_PRIMITIVE        ("block"),
    .MEMORY_SIZE             (DEPTH * 32),
    .MESSAGE_CONTROL         (0),
    .READ_DATA_WIDTH_A       (32),
    .READ_DATA_WIDTH_B       (32),
    .READ_LATENCY_A          (1),
    .READ_LATENCY_B          (1),
    .READ_RESET_VALUE_A      ("0"),
    .READ_RESET_VALUE_B      ("0"),
    .RST_MODE_A              ("SYNC"),
    .RST_MODE_B              ("SYNC"),
    .SIM_ASSERT_CHK          (0),
    .USE_EMBEDDED_CONSTRAINT (0),
    .USE_MEM_INIT            (1),
    .USE_MEM_INIT_MMI        (0),
    .WAKEUP_TIME             ("disable_sleep"),
    .WRITE_DATA_WIDTH_A      (32),
    .WRITE_DATA_WIDTH_B      (32),
    .WRITE_MODE_A            ("write_first"),
    .WRITE_MODE_B            ("write_first")
  ) u_tdpram (
    .clka           (clk),
    .rsta           (1'b0),
    .ena            (porta_en),
    .regcea         (1'b1),
    .wea            (porta_we),
    .addra          (porta_addr),
    .dina           (porta_din),
    .douta          (porta_dout),
    .injectsbiterra (1'b0),
    .injectdbiterra (1'b0),
    .sbiterra       (),
    .dbiterra       (),

    .clkb           (clk),
    .rstb           (1'b0),
    .enb            (portb_en),
    .regceb         (1'b1),
    .web            (portb_we),
    .addrb          (portb_addr),
    .dinb           (portb_din),
    .doutb          (portb_dout),
    .injectsbiterrb (1'b0),
    .injectdbiterrb (1'b0),
    .sbiterrb       (),
    .dbiterrb       (),

    .sleep          (1'b0)
  );

  assign ps_bram_dout        = porta_dout;
  assign avl_s0.read_data    = porta_dout;
  assign avl_s1.read_data    = portb_dout;
  assign avl_s0.request_ready = ~ps_mem_sel;
  assign avl_s1.request_ready = ~ps_mem_sel;

  always @(posedge clk or negedge rest) begin
    if (!rest) begin
      avl_s0.read_data_valid <= 1'b0;
      avl_s1.read_data_valid <= 1'b0;
    end else begin
      avl_s0.read_data_valid <= (~ps_mem_sel) & avl_s0.read;
      avl_s1.read_data_valid <= (~ps_mem_sel) & avl_s1.read;
    end
  end

endmodule
