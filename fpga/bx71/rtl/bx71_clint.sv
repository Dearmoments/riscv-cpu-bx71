// Single-hart machine timer. mtime counts CPU clocks. RV32 software
// programs mtimecmp in low=~0, high, low order to avoid transient IRQs.
module bx71_clint (
  input wire clk, reset_n,
  input wire [2:0] addr,
  input wire wr,
  input wire [31:0] wdata,
  output logic [31:0] rdata,
  output wire mtip,
  input wire trap_timer
);
  logic [63:0] mtime, mtimecmp;
  logic [31:0] latency;
  assign mtip = mtime >= mtimecmp;

  always_ff @(posedge clk) begin
    if (!reset_n) begin
      mtime    <= 0;
      mtimecmp <= '1;
      latency  <= 0;
    end else begin
      if (wr && addr == 0) mtime <= {mtime[63:32], wdata};
      else if (wr && addr == 1) mtime <= {wdata, mtime[31:0]};
      else mtime <= mtime + 64'd1;
      if (wr && addr == 2) mtimecmp[31:0] <= wdata;
      if (wr && addr == 3) mtimecmp[63:32] <= wdata;
      // Difference of the two sampled timestamps, modulo 2^32.
      if (trap_timer) latency <= mtime[31:0] - mtimecmp[31:0];
    end
    case (addr)
      0: rdata <= mtime[31:0];
      1: rdata <= mtime[63:32];
      2: rdata <= mtimecmp[31:0];
      3: rdata <= mtimecmp[63:32];
      4: rdata <= latency;
      5: rdata <= {31'd0, mtip};
      default: rdata <= 0;
    endcase
  end
endmodule
