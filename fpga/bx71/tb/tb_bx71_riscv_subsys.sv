`timescale 1ns / 1ps

module tb_bx71_riscv_subsys #(
  parameter string RAM_INIT_FILE = "bin_init.mem",
  parameter int    MAX_CYCLES    = 1600000,
  parameter string MODE          = "auto"
);
  logic        clk = 1'b0;
  logic        cpu_rst_n = 1'b0;
  logic        ps_mem_sel = 1'b0;
  wire  [31:0] ps_bram_dout;
  wire         uart_tx_pin;
  wire         uart_tx_byte_valid;
  wire  [7:0]  uart_tx_byte;
  wire  [3:0]  gpio_ext_io;
  wire  [31:0] dbg_gpio_odr;
  wire  [31:0] dbg_gpio_mode;
  wire  [31:0] dbg_pc;

  logic rx_push = 0;
  logic [7:0] rx_byte = 0;
  wire rx_full;
  always #10 clk = ~clk; // 50 MHz
  // Raster timing is verified separately in tb_hdmi.
  task automatic send(input string s);
    for (int k = 0; k < s.len(); k++) begin
      @(negedge clk);
      while (rx_full) @(negedge clk);
      rx_push = 1;
      rx_byte = s[k];
    end
    @(negedge clk);
    rx_push = 0;
  endtask

  bx71_riscv_subsys #(
    .RAM_INIT_FILE(RAM_INIT_FILE)
  ) dut (
    .clk                (clk),
    .cpu_rst_n          (cpu_rst_n),
    .ps_mem_sel         (ps_mem_sel),
    .ps_bram_en         (1'b0),
    .ps_bram_we         (4'b0000),
    .ps_bram_addr       (17'd0),
    .ps_bram_din        (32'd0),
    .ps_bram_dout       (ps_bram_dout),
    .clk50              (1'b0),
    .uart_rx_pin        (1'b1),
    .rx_push            (rx_push),
    .rx_byte            (rx_byte),
    .rx_full            (rx_full),
    .uart_tx_pin        (uart_tx_pin),
    .uart_tx_byte_valid (uart_tx_byte_valid),
    .uart_tx_byte       (uart_tx_byte),
    .gpio_ext_io        (gpio_ext_io),
    .ps_gpio_in         (32'd0),
    .dbg_gpio_odr       (dbg_gpio_odr),
    .dbg_gpio_mode      (dbg_gpio_mode),
    .dbg_pc             (dbg_pc)
  );

  bit sent = 0;
  int char_cnt = 0;
  string line_buf = "";

  function automatic bit str_contains(string hay, string needle);
    int hlen = hay.len();
    int nlen = needle.len();
    if (nlen == 0 || nlen > hlen) return 0;
    for (int i = 0; i <= hlen - nlen; i++) begin
      if (hay.substr(i, i + nlen - 1) == needle) return 1;
    end
    return 0;
  endfunction

  always @(posedge clk) begin
    if (cpu_rst_n && uart_tx_byte_valid) begin
      char_cnt++;
      if (uart_tx_byte == 8'h0A) begin
        $display("[SIM UART LINE @ %0t] %s", $time, line_buf);
        if (str_contains(line_buf,"FAIL") || str_contains(line_buf,"FATAL") ||
            str_contains(line_buf,"UNEXPECTED_TRAP")) $fatal(1,"Firmware check failed");
        if (str_contains(line_buf,"[RTOS] ticks=") && !sent) begin
          sent = 1;
          fork
            send("ps\nled on\nled off\nled auto\nclear\ninfo\n");
          join_none
        end
        if (str_contains(line_buf,"00:00:03 timer_accept_cycles=") ||
            str_contains(line_buf,"INFO BX71 RV32I") ||
            str_contains(line_buf,"RV32I_SELFTEST: PASS (7/7)")) begin
          $display("[SIM DONE] Captured %0d UART bytes, PC=0x%08X",char_cnt,dbg_pc);
          $finish;
        end
        line_buf = "";
      end else if (uart_tx_byte != 8'h0D) begin
        line_buf = {line_buf, string'(uart_tx_byte)};
      end
    end
  end

  initial begin
    $display("=== Starting BX71 RV32I xsim Verification (RAM=%s, MODE=%s) ===", RAM_INIT_FILE, MODE);
    cpu_rst_n = 1'b0;
    repeat (10) @(posedge clk);
    @(negedge clk);
    cpu_rst_n = 1'b1;
    repeat (MAX_CYCLES) @(posedge clk);
    $display("[SIM TIMEOUT] char_cnt=%0d, line_buf=\"%s\", PC=0x%08X, GPIO_MODE=0x%08X, GPIO_ODR=0x%08X",
             char_cnt, line_buf, dbg_pc, dbg_gpio_mode, dbg_gpio_odr);
    $finish;
  end
endmodule
