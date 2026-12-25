`timescale 1ns/1ps
// A real instruction stream with arbitrary EX-boundary MTIP injection.
// Handler records mcause/mepc/mstatus/mtval. Only synchronous traps skip PC.
module tb_machine_traps;
  logic clk = 0, rest = 0, mtip = 0;
  always #10 clk = ~clk;
  wire dbg_trap_timer;
  i_avl_bus i();
  i_avl_bus d();
  core dut (
    .clk(clk), .rest(rest), .mtip(mtip), .dbg_trap_timer(dbg_trap_timer),
    .csr_read_data(32'b0), .avl_m0_istr(i.master), .avl_m1_data(d.master)
  );

  logic [31:0] rom[0:63], ram[0:63];
  int writes = 0;
  assign i.request_ready = 1'b1;
  assign d.request_ready = 1'b1;
  always @(posedge clk) begin
    i.read_data_valid <= rest && i.read;
    d.read_data_valid <= rest && d.read;
    if (i.read) i.read_data <= rom[i.address[7:2]];
    if (d.read) d.read_data <= ram[d.address[7:2]];
    if (rest && d.write) begin
      if (d.byte_en !== 4'hf) $fatal(1, "Unexpected partial write");
      ram[d.address[7:2]] <= d.write_data;
      if (d.address == 0) writes++;
    end
  end

  function automatic logic [31:0] addi(input int rd, rs, imm);
    return {imm[11:0], rs[4:0], 3'b000, rd[4:0], 7'h13};
  endfunction
  function automatic logic [31:0] sw(input int rs2, rs1, imm);
    return {imm[11:5], rs2[4:0], rs1[4:0], 3'b010, imm[4:0], 7'h23};
  endfunction
  function automatic logic [31:0] csr(input int addr, rs, op, rd);
    return {addr[11:0], rs[4:0], op[2:0], rd[4:0], 7'h73};
  endfunction
  task automatic check(input string name, input logic [31:0] got, expected);
    if (got !== expected) $fatal(1, "%s got=%x expected=%x", name, got, expected);
  endtask
  task automatic check_trap(input int n, cause, pc);
    check("mcause", ram[8+4*n], cause);
    check("mepc", ram[9+4*n], pc);
    check("mstatus in handler", ram[10+4*n], 32'h1880);
    check("mtval on trap", ram[11+4*n], 0);
  endtask
  task automatic interrupt_at(input int index);
    do @(negedge clk); while (!(dut.de_valid && dut.de_pc == index*4));
    mtip = 1;
    do @(posedge clk); while (!dbg_trap_timer);
    @(negedge clk);
    mtip = 0;
  endtask

  initial begin
    repeat (2000) @(posedge clk);
    $fatal(1, "Trap/return watchdog expired, PC=%x", dut.dbg_pc);
  end
  initial begin
    for (int k=0; k<64; k++) begin
      rom[k] = 32'h00000013;
      ram[k] = 32'hbad0cafe;
    end
    rom[0]  = addi(20,0,32);
    rom[1]  = addi(1,0,128);
    rom[2]  = csr('h305,1,1,0);     // mtvec = 128
    rom[3]  = csr('h304,1,1,0);     // mie.MTIE = 1
    rom[4]  = csr('h300,8,6,0);     // mstatus.MIE = 1
    rom[5]  = csr('h343,1,1,0);     // trap must clear mtval
    rom[6]  = 32'h00000073;         // ecall
    rom[7]  = 32'h00100073;         // ebreak
    rom[8]  = addi(2,0,14);
    rom[9]  = addi(2,2,7);          // interrupted ALU
    rom[10] = sw(2,0,0);            // interrupted store, write exactly once
    rom[11] = 32'h00002183;         // lw x3,0(x0)
    rom[12] = addi(3,3,3);          // interrupt after load-use stall
    rom[13] = 32'h10500073;         // wfi, return to PC+4
    rom[14] = sw(3,0,4);
    rom[15] = csr('h300,0,2,4);
    rom[16] = sw(4,0,8);
    rom[17] = csr('hc00,0,2,5);
    rom[18] = csr('hb00,0,2,6);
    rom[19] = sw(5,0,12);
    rom[20] = sw(6,0,16);
    rom[21] = 32'h0000006f;
    rom[22] = 32'h00000073;         // wrong path, must never trap

    rom[32] = csr('h342,0,2,12);
    rom[33] = csr('h341,0,2,13);
    rom[34] = csr('h300,0,2,14);
    rom[35] = csr('h343,0,2,15);
    rom[36] = sw(12,20,0);
    rom[37] = sw(13,20,4);
    rom[38] = sw(14,20,8);
    rom[39] = sw(15,20,12);
    rom[40] = addi(20,20,16);
    rom[41] = 32'h00064663;         // blt x12,x0,+12
    rom[42] = addi(13,13,4);
    rom[43] = csr('h341,13,1,0);    // write mepc immediately before mret
    rom[44] = 32'h30200073;
    rom[45] = sw(20,0,24);          // must be flushed

    repeat (5) @(negedge clk);
    rest = 1;
    interrupt_at(9);
    interrupt_at(10);
    interrupt_at(12);
    do @(negedge clk); while (!(dut.de_valid && dut.de_pc == 52));
    repeat (16) @(negedge clk);
    check("WFI holds EX", dut.de_pc, 52);
    interrupt_at(13);
    repeat (150) @(negedge clk);
    check_trap(0,11,24);
    check_trap(1,3,28);
    check_trap(2,32'h80000007,36);
    check_trap(3,32'h80000007,40);
    check_trap(4,32'h80000007,48);
    check_trap(5,32'h80000007,56);
    check("single store", writes, 1);
    check("alu replay", ram[0], 21);
    check("load-use replay", ram[1], 24);
    check("MIE restored", ram[2], 32'h1888);
    check("cycle/mcycle", ram[4], ram[3]+1);
    check("wrong-path store", ram[6], 32'hbad0cafe);
    check("no extra trap", ram[32], 32'hbad0cafe);
    $display("MACHINE_TRAPS: PASS");
    $finish;
  end
endmodule
