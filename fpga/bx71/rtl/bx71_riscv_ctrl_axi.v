`timescale 1ns / 1ps
// =============================================================================
// BX71 RISC-V Control, Debug & Zero-Loss UART TX Capture AXI4-Lite Slave
// Base Address: 0x43C0_0000 (4 KB)
// Register Map:
//   0x00 CTRL          (R/W): [0]=cpu_run (0=reset+PS BRAM access, 1=run),
//                             [1]=W1P clear UART FIFO & counters
//   0x04 STATUS        (RO) : [31:16]=0xB710, [14:4]=fifo_cnt(11b),
//                             [3]=fpga_key0_n, [2]=fifo_full, [1]=fifo_empty, [0]=cpu_run
//   0x08 UART_POP      (RO) : [31]=valid(!empty), [7:0]=popped ASCII byte
//   0x0C UART_PEEK     (RO) : [31]=valid(!empty), [7:0]=front ASCII byte (no pop)
//   0x10 UART_TX_TOTAL (RO) : Total bytes written to RISC-V UART->DR
//   0x14 GPIO_ODR      (RO) : Live RISC-V GPIO->ODR
//   0x18 GPIO_MODE     (RO) : Live RISC-V GPIO->MODE
//   0x1C CYCLE_CNT     (RO) : RISC-V clock cycles elapsed while cpu_run==1
//   0x20 RISCV_PC      (RO) : Live RISC-V IF PC
//   0x2C CLOCK_HZ      (RO) : PL clock frequency in Hz, zero on legacy designs
//   0x28 UART_RX       (R/W): read bit0=busy; write bits7:0=push byte when ready
//   0x24 GPIO_IN_OVRD  (R/W): PS-controlled input vector fed to GPIO[31:4]
// =============================================================================
module bx71_riscv_ctrl_axi (
  input  wire        S_AXI_ACLK,
  input  wire        S_AXI_ARESETN,

  // AXI4-Lite Write Address
  input  wire [11:0] S_AXI_AWADDR,
  input  wire [2:0]  S_AXI_AWPROT,
  input  wire        S_AXI_AWVALID,
  output wire        S_AXI_AWREADY,

  // AXI4-Lite Write Data
  input  wire [31:0] S_AXI_WDATA,
  input  wire [3:0]  S_AXI_WSTRB,
  input  wire        S_AXI_WVALID,
  output wire        S_AXI_WREADY,

  // AXI4-Lite Write Response
  output wire [1:0]  S_AXI_BRESP,
  output reg         S_AXI_BVALID,
  input  wire        S_AXI_BREADY,

  // AXI4-Lite Read Address
  input  wire [11:0] S_AXI_ARADDR,
  input  wire [2:0]  S_AXI_ARPROT,
  input  wire        S_AXI_ARVALID,
  output wire        S_AXI_ARREADY,

  // AXI4-Lite Read Data
  output reg  [31:0] S_AXI_RDATA,
  output wire [1:0]  S_AXI_RRESP,
  output reg         S_AXI_RVALID,
  input  wire        S_AXI_RREADY,

  // RISC-V Subsystem Control & Telemetry
  output reg         cpu_run,
  output reg  [31:0] ps_gpio_in,
  input  wire        fpga_key0_n,
  input  wire        uart_tx_byte_valid,
  input  wire [7:0]  uart_tx_byte,
  output wire        rx_push,
  output reg  [7:0]  rx_byte,
  input  wire        rx_full,
  input  wire [31:0] dbg_gpio_odr,
  input  wire [31:0] dbg_gpio_mode,
  input  wire [31:0] dbg_pc,
  output reg  [31:0] uart_tx_total
);

  // 1024-byte circular UART TX capture FIFO (infers BRAM / LUTRAM cleanly)
  reg  [7:0]  fifo_mem [0:1023];
  reg  [9:0]  fifo_wr_ptr;
  reg  [9:0]  fifo_rd_ptr;
  reg  [10:0] fifo_cnt;
  wire        fifo_empty = (fifo_cnt == 11'd0);
  wire        fifo_full  = (fifo_cnt == 11'd1024);

  reg  [31:0] cycle_cnt;

  // AXI4-Lite Write handshake latches
  reg         aw_latched;
  reg  [11:0] aw_addr_reg;
  reg         w_latched;
  reg  [31:0] w_data_reg;
  reg         w_strb0_reg;
  reg         rx_pending;

  assign S_AXI_AWREADY = (~aw_latched) & (~S_AXI_BVALID);
  assign S_AXI_WREADY  = (~w_latched)  & (~S_AXI_BVALID);
  assign S_AXI_BRESP   = 2'b00;
  assign S_AXI_RRESP   = 2'b00;

  wire aw_fire = S_AXI_AWVALID & S_AXI_AWREADY;
  wire w_fire  = S_AXI_WVALID  & S_AXI_WREADY;
  wire wr_exec = (aw_latched | aw_fire) & (w_latched | w_fire) & (~S_AXI_BVALID);
  wire [11:0] wr_addr = aw_latched ? aw_addr_reg : S_AXI_AWADDR;
  wire [31:0] wr_data = w_latched  ? w_data_reg  : S_AXI_WDATA;
  wire        wr_low = w_latched ? w_strb0_reg : S_AXI_WSTRB[0];
  wire        wr_clr_pulse = wr_exec & (wr_addr[5:2] == 4'h0) & wr_data[1];

  // AXI4-Lite Read handshake
  assign S_AXI_ARREADY = (~S_AXI_RVALID);
  wire ar_fire  = S_AXI_ARVALID & S_AXI_ARREADY;
  wire fifo_pop = ar_fire & (S_AXI_ARADDR[5:2] == 4'h2) & (~fifo_empty);
  wire fifo_psh = cpu_run & uart_tx_byte_valid & (~fifo_full);

  // A pin byte may fill the last FIFO slot between the PS status
  // read and data write. Hold the PS byte until the FIFO accepts it.
  assign rx_push = cpu_run && rx_pending && !rx_full;
  always @(posedge S_AXI_ACLK) begin
    if (!S_AXI_ARESETN || !cpu_run || wr_clr_pulse) begin
      rx_pending <= 1'b0;
      rx_byte <= 8'd0;
    end else begin
      if (rx_push) rx_pending <= 1'b0;
      if (wr_exec && wr_addr[5:2] == 4'hA && wr_low && !rx_pending) begin
        rx_pending <= 1'b1;
        rx_byte <= wr_data[7:0];
      end
    end
  end

  // Write channel & Control registers
  always @(posedge S_AXI_ACLK) begin
    if (!S_AXI_ARESETN) begin
      aw_latched   <= 1'b0;
      aw_addr_reg  <= 12'd0;
      w_latched    <= 1'b0;
      w_data_reg   <= 32'd0;
      w_strb0_reg  <= 1'b0;
      S_AXI_BVALID <= 1'b0;
      cpu_run      <= 1'b0;
      ps_gpio_in   <= 32'd0;
    end else begin
      if (wr_exec) begin
        aw_latched   <= 1'b0;
        w_latched    <= 1'b0;
        S_AXI_BVALID <= 1'b1;
        case (wr_addr[5:2])
          4'h0: cpu_run    <= wr_data[0];
          4'h9: ps_gpio_in <= wr_data;
          default: ;
        endcase
      end else begin
        if (aw_fire) begin
          aw_latched  <= 1'b1;
          aw_addr_reg <= S_AXI_AWADDR;
        end
        if (w_fire) begin
          w_latched  <= 1'b1;
          w_data_reg <= S_AXI_WDATA;
          w_strb0_reg <= S_AXI_WSTRB[0];
        end
        if (S_AXI_BVALID && S_AXI_BREADY) begin
          S_AXI_BVALID <= 1'b0;
        end
      end
    end
  end

  // UART TX Capture FIFO & counters
  always @(posedge S_AXI_ACLK) begin
    if (!S_AXI_ARESETN || wr_clr_pulse) begin
      fifo_wr_ptr   <= 10'd0;
      fifo_rd_ptr   <= 10'd0;
      fifo_cnt      <= 11'd0;
      uart_tx_total <= 32'd0;
      cycle_cnt     <= 32'd0;
    end else begin
      if (cpu_run) begin
        cycle_cnt <= cycle_cnt + 32'd1;
      end
      if (cpu_run && uart_tx_byte_valid) begin
        uart_tx_total <= uart_tx_total + 32'd1;
      end
      if (fifo_psh) begin
        fifo_mem[fifo_wr_ptr] <= uart_tx_byte;
        fifo_wr_ptr           <= fifo_wr_ptr + 10'd1;
      end
      if (fifo_pop) begin
        fifo_rd_ptr <= fifo_rd_ptr + 10'd1;
      end
      case ({fifo_psh, fifo_pop})
        2'b10:   fifo_cnt <= fifo_cnt + 11'd1;
        2'b01:   fifo_cnt <= fifo_cnt - 11'd1;
        default: fifo_cnt <= fifo_cnt;
      endcase
    end
  end

  // Read channel
  wire [7:0] fifo_front_byte = fifo_mem[fifo_rd_ptr];

  always @(posedge S_AXI_ACLK) begin
    if (!S_AXI_ARESETN) begin
      S_AXI_RVALID <= 1'b0;
      S_AXI_RDATA  <= 32'd0;
    end else begin
      if (ar_fire) begin
        S_AXI_RVALID <= 1'b1;
        case (S_AXI_ARADDR[5:2])
          4'h0: S_AXI_RDATA <= {31'd0, cpu_run};
          4'h1: S_AXI_RDATA <= {16'hB710, 1'b0, fifo_cnt, fpga_key0_n, fifo_full, fifo_empty, cpu_run};
          4'h2: S_AXI_RDATA <= {~fifo_empty, 23'd0, fifo_front_byte};
          4'h3: S_AXI_RDATA <= {~fifo_empty, 23'd0, fifo_front_byte};
          4'h4: S_AXI_RDATA <= uart_tx_total;
          4'h5: S_AXI_RDATA <= dbg_gpio_odr;
          4'h6: S_AXI_RDATA <= dbg_gpio_mode;
          4'h7: S_AXI_RDATA <= cycle_cnt;
          4'h8: S_AXI_RDATA <= dbg_pc;
          4'h9: S_AXI_RDATA <= ps_gpio_in;
          4'hB: S_AXI_RDATA <= 32'd50000000;
          4'hA: S_AXI_RDATA <= {31'd0, rx_full || rx_pending || !cpu_run};
          default: S_AXI_RDATA <= 32'h0000_0000;
        endcase
      end else if (S_AXI_RVALID && S_AXI_RREADY) begin
        S_AXI_RVALID <= 1'b0;
      end
    end
  end

endmodule
