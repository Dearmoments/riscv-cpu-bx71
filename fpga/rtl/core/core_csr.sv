module core_csr (
  input  logic        clk, rest, mtip,
  input  logic [11:0] read_addr,
  output logic [31:0] read_data,
  input  logic        write_en,
  input  logic [11:0] write_addr,
  input  logic [31:0] write_data,
  input  logic        trap, mret,
  input  logic [31:0] trap_pc, trap_cause,
  output logic        timer_irq, wake,
  output logic [31:0] mtvec, mepc
);
  // One hart, machine mode only. MPP is hardwired to M, mtvec to direct mode.
  logic mie_global, mpie, mtie;
  logic [31:0] mscratch, mcause, mtval;
  logic [63:0] mcycle;
  assign wake = mtie && mtip;
  assign timer_irq = mie_global && wake;

  always_comb begin
    case (read_addr)
      12'h300: read_data = {19'd0, 2'b11, 3'd0, mpie, 3'd0, mie_global, 3'd0};
      12'h304: read_data = {24'd0, mtie, 7'd0};
      12'h305: read_data = mtvec;
      12'h340: read_data = mscratch;
      12'h341: read_data = mepc;
      12'h342: read_data = mcause;
      12'h343: read_data = mtval;
      12'h344: read_data = {24'd0, mtip, 7'd0};
      12'hb00, 12'hc00: read_data = mcycle[31:0];
      12'hb80, 12'hc80: read_data = mcycle[63:32];
      12'hf14: read_data = 32'd0; // mhartid
      default: read_data = 32'd0;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rest) begin
      mie_global <= 1'b0;
      mpie       <= 1'b0;
      mtie       <= 1'b0;
      mtvec      <= 32'd0;
      mepc       <= 32'd0;
      mcause     <= 32'd0;
      mtval      <= 32'd0;
      mscratch   <= 32'd0;
      mcycle     <= 64'd0;
    end else begin
      mcycle <= mcycle + 64'd1;
      if (trap) begin
        mpie       <= mie_global;
        mie_global <= 1'b0;
        mepc       <= trap_pc;
        mcause     <= trap_cause;
        mtval      <= 32'd0;
      end else if (mret) begin
        mie_global <= mpie;
        mpie       <= 1'b1;
      end else if (write_en) begin
        case (write_addr)
          12'h300: begin mie_global <= write_data[3]; mpie <= write_data[7]; end
          12'h304: mtie <= write_data[7];
          12'h305: mtvec <= {write_data[31:2], 2'b00};
          12'h340: mscratch <= write_data;
          12'h341: mepc <= {write_data[31:1], 1'b0};
          12'h342: mcause <= write_data;
          12'h343: mtval <= write_data;
          12'hb00: mcycle <= {mcycle[63:32], write_data};
          12'hb80: mcycle <= {write_data, mcycle[31:0]};
          default: ;
        endcase
      end
    end
  end
endmodule
