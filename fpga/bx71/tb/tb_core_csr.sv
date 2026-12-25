`timescale 1ns / 1ps

module tb_core_csr;
  logic        clk = 1'b0;
  logic        rest = 1'b0;
  always #10 clk = ~clk;

  logic        csr_read;
  logic [11:0] csr_read_addr;
  logic [31:0] csr_read_data;
  logic        csr_write;
  logic [11:0] csr_write_addr;
  logic [31:0] csr_write_data;
  logic [31:0] dbg_pc;

  i_avl_bus avl_istr();
  i_avl_bus avl_data();

  core #(.EXTERNAL_CSR(1'b1)) dut (
    .mtip           (1'b0),
    .dbg_trap_timer (),
    .clk            (clk),
    .rest           (rest),
    .csr_read       (csr_read),
    .csr_read_addr  (csr_read_addr),
    .csr_read_data  (csr_read_data),
    .csr_write      (csr_write),
    .csr_write_addr (csr_write_addr),
    .csr_write_data (csr_write_data),
    .avl_m0_istr    (avl_istr.master),
    .avl_m1_data    (avl_data.master),
    .dbg_pc         (dbg_pc)
  );

  // Simple 64-word instruction ROM & data RAM (1-cycle latency Avalon)
  logic [31:0] imem [0:63];
  logic [31:0] dmem [0:63];

  // Mock CSR registers: 0x340 (mscratch) and 0x305 (mtvec)
  logic [31:0] csr_mscratch;
  logic [31:0] csr_mtvec;
  int          csr_rd_cnt_340;
  int          csr_wr_cnt_340;

  always @(*) begin
    case (csr_read_addr)
      12'h340: csr_read_data = csr_mscratch;
      12'h305: csr_read_data = csr_mtvec;
      default: csr_read_data = 32'd0;
    endcase
  end

  always @(posedge clk or negedge rest) begin
    if (!rest) begin
      csr_mscratch   <= 32'd0;
      csr_mtvec      <= 32'd0;
      csr_rd_cnt_340 <= 0;
      csr_wr_cnt_340 <= 0;
    end else begin
      if (csr_read && csr_read_addr == 12'h340) csr_rd_cnt_340 <= csr_rd_cnt_340 + 1;
      if (csr_write) begin
        case (csr_write_addr)
          12'h340: begin csr_mscratch <= csr_write_data; csr_wr_cnt_340 <= csr_wr_cnt_340 + 1; end
          12'h305: begin csr_mtvec    <= csr_write_data; end
          default: ;
        endcase
      end
    end
  end

  // Avalon instruction port responder (standard 1-cycle registered slave)
  assign avl_istr.request_ready = 1'b1;
  always @(posedge clk or negedge rest) begin
    if (!rest) begin
      avl_istr.read_data       <= 32'd0;
      avl_istr.read_data_valid <= 1'b0;
    end else begin
      avl_istr.read_data_valid <= avl_istr.read;
      if (avl_istr.read) avl_istr.read_data <= imem[avl_istr.address[7:2]];
    end
  end

  // Avalon data port responder (standard 1-cycle registered slave)
  assign avl_data.request_ready = 1'b1;
  always @(posedge clk or negedge rest) begin
    if (!rest) begin
      avl_data.read_data       <= 32'd0;
      avl_data.read_data_valid <= 1'b0;
    end else begin
      avl_data.read_data_valid <= avl_data.read;
      if (avl_data.read)  avl_data.read_data <= dmem[avl_data.address[7:2]];
      if (avl_data.write) begin
        if (avl_data.byte_en[0]) dmem[avl_data.address[7:2]][ 7: 0] <= avl_data.write_data[ 7: 0];
        if (avl_data.byte_en[1]) dmem[avl_data.address[7:2]][15: 8] <= avl_data.write_data[15: 8];
        if (avl_data.byte_en[2]) dmem[avl_data.address[7:2]][23:16] <= avl_data.write_data[23:16];
        if (avl_data.byte_en[3]) dmem[avl_data.address[7:2]][31:24] <= avl_data.write_data[31:24];
      end
    end
  end

  // Helper encoders
  function automatic logic [31:0] enc_addi(input int rd, input int rs1, input int imm);
    return {imm[11:0], rs1[4:0], 3'b000, rd[4:0], 7'b0010011};
  endfunction
  function automatic logic [31:0] enc_sw(input int rs2, input int rs1, input int imm);
    return {imm[11:5], rs2[4:0], rs1[4:0], 3'b010, imm[4:0], 7'b0100011};
  endfunction
  function automatic logic [31:0] enc_csr(input logic [11:0] csr, input int rs1_zimm, input int funct3, input int rd);
    return {csr, rs1_zimm[4:0], funct3[2:0], rd[4:0], 7'b1110011};
  endfunction

  int fail = 0;
  task automatic check_eq(input string label, input logic [31:0] got, input logic [31:0] exp);
    if (got === exp) $display("[PASS] %s = 0x%08X", label, got);
    else begin
      $display("[FAIL] %s: got 0x%08X, exp 0x%08X", label, got, exp);
      fail++;
    end
  endtask

  initial begin
    for (int i = 0; i < 64; i++) begin imem[i] = 32'h00000013; dmem[i] = 32'd0; end

    // Program verifying all 6 CSR ops, EX->EX forwarding, MW->EX forwarding, and rd=x0 / rs1=x0 rules:
    //  0: addi x1, x0, 0x0A         -> x1 = 0x0A
    //  1: csrrw x2, mscratch, x1    -> mscratch = 0x0A, x2 = 0x00 (initial)
    //  2: csrrsi x3, mscratch, 0x05 -> EX->EX fwd! old=0x0A -> x3=0x0A, mscratch=0x0F
    //  3: nop
    //  4: csrrci x4, mscratch, 0x03 -> MW->EX fwd! old=0x0F -> x4=0x0F, mscratch=0x0C
    //  5: csrrwi x5, mscratch, 0x15 -> EX->EX fwd! old=0x0C -> x5=0x0C, mscratch=0x15
    //  6: csrrs x0, mscratch, x1    -> rd=x0 MUST still read old CSR! mscratch = 0x15 | 0x0A = 0x1F
    //  7: addi x6, x0, 0x06         -> x6 = 0x06
    //  8: csrrc x7, mscratch, x6    -> old=0x1F -> x7=0x1F, mscratch = 0x1F & ~0x06 = 0x19
    //  9: csrrs x8, mscratch, x0    -> rs1=x0 MUST NOT write! x8=0x19, mscratch stays 0x19
    // 10: csrrw x0, mtvec, x1       -> rd=x0 on CSRRW writes mtvec=0x0A
    // 11: csrrw x9, mscratch, x0    -> x9=0x19, mscratch=0x00
    // 12..19: store results x2..x9 to dmem[0..7]
    // 20: jal x0, 0 (halt)
    imem[ 0] = enc_addi(1, 0, 12'h00A);
    imem[ 1] = enc_csr(12'h340, 1, 3'b001, 2); // csrrw x2, mscratch, x1
    imem[ 2] = enc_csr(12'h340, 5, 3'b110, 3); // csrrsi x3, mscratch, 5 (EX->EX)
    imem[ 3] = 32'h00000013;                   // nop
    imem[ 4] = enc_csr(12'h340, 3, 3'b111, 4); // csrrci x4, mscratch, 3 (MW->EX)
    imem[ 5] = enc_csr(12'h340, 21, 3'b101, 5);// csrrwi x5, mscratch, 0x15 (EX->EX)
    imem[ 6] = enc_csr(12'h340, 1, 3'b010, 0); // csrrs x0, mscratch, x1 (rd=0 read!)
    imem[ 7] = enc_addi(6, 0, 12'h006);
    imem[ 8] = enc_csr(12'h340, 6, 3'b011, 7); // csrrc x7, mscratch, x6
    imem[ 9] = enc_csr(12'h340, 0, 3'b010, 8); // csrrs x8, mscratch, x0 (no write)
    imem[10] = enc_csr(12'h305, 1, 3'b001, 0); // csrrw x0, mtvec, x1
    imem[11] = enc_csr(12'h340, 0, 3'b001, 9); // csrrw x9, mscratch, x0
    imem[12] = enc_sw(2, 0, 0);
    imem[13] = enc_sw(3, 0, 4);
    imem[14] = enc_sw(4, 0, 8);
    imem[15] = enc_sw(5, 0, 12);
    imem[16] = enc_sw(7, 0, 16);
    imem[17] = enc_sw(8, 0, 20);
    imem[18] = enc_sw(9, 0, 24);
    imem[19] = 32'h0000006F; // j .

    rest = 1'b0;
    repeat (5) @(negedge clk);
    rest = 1'b1;
    $monitoroff;
    repeat (80) @(posedge clk);

    $display("=== CSR DATAPATH & FORWARDING VERIFICATION ===");
    check_eq("x2 (csrrw old)",   dmem[0], 32'h00000000);
    check_eq("x3 (csrrsi EX->EX)", dmem[1], 32'h0000000A);
    check_eq("x4 (csrrci MW->EX)", dmem[2], 32'h0000000F);
    check_eq("x5 (csrrwi EX->EX)", dmem[3], 32'h0000000C);
    check_eq("x7 (csrrc after rd=0 csrrs)", dmem[4], 32'h0000001F);
    check_eq("x8 (csrrs rs1=0 read)",       dmem[5], 32'h00000019);
    check_eq("x9 (csrrw final old)",        dmem[6], 32'h00000019);
    check_eq("mscratch final",              csr_mscratch, 32'h00000000);
    check_eq("mtvec final",                 csr_mtvec,    32'h0000000A);
    if (csr_wr_cnt_340 == 7) $display("[PASS] mscratch write count = 7 (rs1=x0 suppressed)");
    else begin
      $display("[FAIL] mscratch write count: got %0d, exp 7", csr_wr_cnt_340);
      fail++;
    end

    if (fail == 0) $display("CSR_TEST: PASS");
    else           $display("CSR_TEST: FAIL (%0d errors)", fail);
    $finish;
  end
endmodule
