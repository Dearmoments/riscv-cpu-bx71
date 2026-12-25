`timescale 1ns / 1ps
module tb_uart_bridge;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  logic [11:0] wa, ra;
  logic [31:0] wd;
  logic [3:0] strb;
  logic wav = 0, wv = 0, rav = 0;
  wire [31:0] rd;
  wire [7:0] tx_byte, rx_byte;
  wire rx_push, rx_full, tx_valid, tx, cpu_run, bv, rv;
  logic loopback = 0, pin_rx = 1;
  i_avl_bus bus();

  bx71_riscv_ctrl_axi ctrl (
    .S_AXI_AWREADY(), .S_AXI_WREADY(), .S_AXI_ARREADY(), .S_AXI_BRESP(), .S_AXI_RRESP(),
    .ps_gpio_in(), .uart_tx_total(),
    .S_AXI_ACLK(clk), .S_AXI_ARESETN(rst_n),
    .S_AXI_AWADDR(wa), .S_AXI_AWVALID(wav), .S_AXI_AWPROT(3'b0),
    .S_AXI_WVALID(wv), .S_AXI_WDATA(wd), .S_AXI_WSTRB(strb),
    .S_AXI_BREADY(1'b1), .S_AXI_BVALID(bv),
    .S_AXI_ARADDR(ra), .S_AXI_ARVALID(rav), .S_AXI_ARPROT(3'b0),
    .S_AXI_RDATA(rd), .S_AXI_RREADY(1'b1), .S_AXI_RVALID(rv),
    .cpu_run(cpu_run), .fpga_key0_n(1'b1),
    .uart_tx_byte_valid(tx_valid), .uart_tx_byte(tx_byte),
    .rx_push(rx_push), .rx_byte(rx_byte), .rx_full(rx_full),
    .dbg_gpio_odr(32'b0), .dbg_gpio_mode(32'b0), .dbg_pc(32'b0)
  );
  uart dut (
    .clk(clk), .rest(rst_n && cpu_run), .avl_s0(bus),
    .rx(loopback ? tx : pin_rx), .tx(tx),
    .tx_byte_valid(tx_valid), .tx_byte(tx_byte),
    .rx_push(rx_push), .rx_byte(rx_byte), .rx_full(rx_full)
  );

  task automatic axi_write(input logic [11:0] addr, input logic [31:0] data,
                            input logic [3:0] st = 15, input integer skew = 0);
    @(negedge clk);
    wa = addr; wd = data; strb = st;
    wav = skew >= 0; wv = skew <= 0;
    if (skew != 0) begin
      @(negedge clk);
      wav = !wav; wv = !wv;
      if (skew < 0) begin wd = ~data; strb = ~st; end
      else wa = 0;
    end
    @(negedge clk);
    wav = 0; wv = 0;
    if (bv !== 1'b1) $fatal(1, "Missing write response");
    @(negedge clk);
  endtask
  task automatic axi_check(input logic [11:0] addr, input logic [31:0] value);
    @(negedge clk);
    ra = addr; rav = 1;
    @(negedge clk);
    rav = 0;
    if (rv !== 1'b1 || rd !== value)
      $fatal(1, "AXI[%h] %h expected %h", addr, rd, value);
  endtask
  task automatic store(input logic [31:0] addr, input logic [31:0] value);
    @(negedge clk);
    bus.address = addr; bus.write_data = value; bus.write = 1;
    @(negedge clk);
    bus.write = 0;
  endtask
  task automatic check(input logic [31:0] addr, input logic [31:0] value);
    @(negedge clk);
    bus.address = addr; bus.read = 1;
    @(negedge clk);
    bus.read = 0;
    if (bus.read_data_valid !== 1'b1 || bus.read_data !== value)
      $fatal(1, "UART[%h] %h expected %h", addr, bus.read_data, value);
  endtask

  localparam integer BIT_CLKS = 16;
  task automatic frame(input logic [7:0] data, input logic stop_bit = 1);
    @(negedge clk);
    pin_rx = 0;
    repeat (BIT_CLKS) @(negedge clk);
    for (int i=0; i<8; i++) begin
      pin_rx = data[i];
      repeat (BIT_CLKS) @(negedge clk);
    end
    pin_rx = stop_bit;
    repeat (BIT_CLKS) @(negedge clk);
    pin_rx = 1;
    repeat (BIT_CLKS) @(negedge clk);
  endtask

  initial begin
    bus.read = 0; bus.write = 0; bus.byte_en = 15;
    repeat (4) @(negedge clk);
    rst_n = 1;
    axi_check('h28, 1);
    axi_write(0, 1);
    store(0, BIT_CLKS-1);
    check(4, 1);
    check(8, 0);
    axi_write('h28, 'h70, 1, -1); // W first
    axi_write('h28, 'h73, 1, 1);  // AW first
    axi_write('h28, 'hFF, 14, -1);
    check(12, 2);
    check(8, 'h80000070);
    check(8, 'h80000073);
    check(8, 0);

    // TX tap, pin loopback and a start glitch shorter than half a bit.
    loopback = 1;
    store(8, 'ha5);
    axi_check(8, 'h800000a5);
    repeat (BIT_CLKS*11) @(negedge clk);
    check(8, 'h800000a5);
    loopback = 0;
    pin_rx = 0; repeat (2) @(negedge clk);
    pin_rx = 1; repeat (BIT_CLKS*11) @(negedge clk);
    check(12, 0);
    frame('h6c);
    frame('hff, 0);
    check(4, 'h13);
    check(8, 'h8000006c);
    check(8, 0);
    store(4, 'h10);
    check(4, 1);

    // Verify wrap, overflow indication, AXI backpressure and in-flight byte.
    for (int i=0; i<128; i++) axi_write('h28, i);
    check(12, 128);
    check(4, 7);
    axi_check('h28, 1);
    frame('he3);
    check(4, 15);
    axi_write('h28, 'hca);
    for (int i=0; i<128; i++) check(8, 'h80000000 | i);
    check(8, 'h800000ca);
    check(12, 0);
    axi_check('h28, 0);
    store(4, 8);
    check(4, 1);
    $display("UART_BRIDGE PASS (AXI, PS RX injection, pin RX/TX, framing, 128-byte FIFO)");
    $finish;
  end
endmodule
