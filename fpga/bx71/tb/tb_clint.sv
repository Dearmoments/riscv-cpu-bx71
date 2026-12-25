`timescale 1ns/1ps
module tb_clint;
  logic clk = 0, reset_n = 0, wr = 0, trap_timer = 0;
  logic [2:0] addr = 0;
  logic [31:0] wdata = 0;
  wire [31:0] rdata;
  wire mtip;
  always #10 clk = ~clk;
  bx71_clint dut(.*);
  task automatic put(input [2:0] index, input [31:0] value);
    @(negedge clk);
    wr = 1;
    addr = index;
    wdata = value;
    @(posedge clk);
    #1;
    wr = 0;
  endtask
  task automatic check(input [2:0] index, input [31:0] expected);
    @(negedge clk);
    addr = index;
    @(posedge clk);
    #1;
    if (rdata !== expected) $fatal(1,"CLINT reg %d got %h expected %h", index, rdata, expected);
  endtask
  initial begin
    repeat (3) @(negedge clk);
    reset_n = 1;
    check(2,32'hffffffff);
    check(3,32'hffffffff);
    put(2,2);
    put(3,1);
    put(0,32'hfffffffe);
    // Deadlines on the far side of a carry must not fire early.
    repeat (3) begin
      @(negedge clk);
      if (mtip !== 0) $fatal(1,"Early MTIP");
    end
    @(negedge clk);
    if (mtip !== 0) $fatal(1,"MTIP before equality");
    @(negedge clk);
    if (mtip !== 1) $fatal(1,"No MTIP at equality");
    repeat(3) @(negedge clk);
    trap_timer = 1;
    @(negedge clk);
    trap_timer = 0;
    check(4,3);
    check(5,1);
    check(1,1);
    put(2,32'hffffffff);
    put(3,2);
    put(2,0);
    check(5,0);
    check(4,3);
    $display("CLINT PASS: 64-bit carry, deadline, IRQ, latency and rearm");
    $finish;
  end
endmodule
