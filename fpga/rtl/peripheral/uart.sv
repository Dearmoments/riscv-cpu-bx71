module uart (
  input  logic       clk,
  input  logic       rest,
  i_avl_bus.slave    avl_s0,
  input  logic       rx,
  input  wire        rx_push, // synchronous byte from Zynq UART1
  input  wire [7:0]  rx_byte,
  output wire        rx_full,
  output logic       tx,
  output logic       tx_byte_valid,
  output logic [7:0] tx_byte
);
/***************************************************************************
寄存器组
***************************************************************************/
logic[15:0] reg_div;
logic[31:0] reg_sr;
logic[7:0]  reg_t_dr;
logic[7:0]  reg_r_dr;
logic[7:0]  reg_rcv_count;
wire rx_available = |reg_rcv_count;
/***************************************************************************
变量
***************************************************************************/
logic       send_start;
logic[10:0] t_data;
logic[15:0] t_baud_count;
logic[3:0]  t_count;
logic       send_done;
/***************************************************************************
读写寄存器控制
***************************************************************************/
always @(posedge clk or negedge rest) begin
  if(!rest) begin
    reg_div          <= 16'd0;
    reg_t_dr         <= 8'd0;
    avl_s0.read_data <= 32'd0;
  end
  else begin
    if(avl_s0.write) begin
      if(avl_s0.address[3:2]==2'd0) reg_div<=avl_s0.write_data[15:0];
      if(avl_s0.address[3:2]==2'd2) reg_t_dr<=avl_s0.write_data[7:0];
    end
    else begin
      if(avl_s0.read) begin
        case(avl_s0.address[3:2])
          2'd0:avl_s0.read_data<={16'd0,reg_div};
          2'd1:avl_s0.read_data<=reg_sr;
          2'd2:avl_s0.read_data<=rx_available ? {1'b1,23'd0,reg_r_dr} : 32'd0;
          2'd3:avl_s0.read_data<={24'd0,reg_rcv_count};
          default:begin end
        endcase
      end
    end
  end
end
always @(posedge clk) begin
  avl_s0.read_data_valid<=avl_s0.read;
end
assign avl_s0.request_ready = 1;
/***************************************************************************
发送数据
***************************************************************************/
assign t_data={2'd3,reg_t_dr,1'd0};
assign send_start = avl_s0.write&&avl_s0.address[3:2]==2'd2;
/*产生指定波特率信号*/
always @(posedge clk or negedge rest) begin
  if(!rest) begin
    t_baud_count<=1'd0;
  end
  else begin
    if(send_start||(t_baud_count==reg_div)) begin
      t_baud_count<=0;
    end
    else begin
      t_baud_count<=t_baud_count+1;
    end
    
  end
end
/*发送*/
always @(posedge clk or negedge rest) begin
  if(!rest) begin
    t_count<=4'd10;
  end
  else begin
    if(send_start) begin
      t_count<=0;
    end
    else begin
      if((t_baud_count==reg_div) && (t_count != 4'd10)) begin
        t_count <= t_count + 4'd1;
      end
    end
  end
end
assign tx = t_data[t_count];
/*状态机存器管理*/
assign send_done      = (t_count == 4'd10);
assign tx_byte_valid  = send_start;
assign tx_byte        = avl_s0.write_data[7:0];

// 8N1 receiver. DIV is clocks per bit minus one. A low start must
// survive a half-bit check. Sample data and stop bits at their centers.
(* ASYNC_REG = "TRUE" *) logic [1:0] rx_sync;
logic [15:0] sample_wait;
logic [3:0] rx_phase; // 0 idle, 1 start, 2..9 data, 10 stop
logic [7:0] rx_shift;
wire pin_stop = rx_phase == 4'd10 && sample_wait == 16'd0;
always @(posedge clk or negedge rest) begin
  if (!rest) begin
    rx_sync <= 2'b11;
    rx_phase <= 0;
    rx_shift <= 0;
    sample_wait <= 0;
  end else begin
    rx_sync <= {rx_sync[0], rx};
    if (rx_phase == 0) begin
      if (!rx_sync[1] && reg_div >= 3) begin
        rx_phase <= 1;
        sample_wait <= reg_div >> 1;
      end
    end else if (sample_wait != 0) begin
      sample_wait <= sample_wait - 1'b1;
    end else begin
      sample_wait <= reg_div;
      if (rx_phase == 10 || (rx_phase == 1 && rx_sync[1]))
        rx_phase <= 0;
      else begin
        rx_phase <= rx_phase + 1'b1;
        if (rx_phase >= 2)
          rx_shift <= {rx_sync[1], rx_shift[7:1]};
      end
    end
  end
end

// One staging register absorbs a simultaneous PS byte and pin stop.
// DR reads pop once. The empty value is zero, including bit 31.
logic [7:0] rx_fifo [0:127];
logic [6:0] rd_ptr, wr_ptr;
logic [7:0] pin_data;
logic pin_pending, overrun, frame_error;
wire pop = avl_s0.read && avl_s0.address[3:2] == 2 && rx_available;
wire clear_err = avl_s0.write && avl_s0.address[3:2] == 1;
wire space = !rx_full || pop;
wire pin_done = pin_stop && rx_sync[1];
wire take_pin = pin_pending && !rx_push;
wire enqueue = space && (rx_push || pin_pending);

assign rx_full = reg_rcv_count[7];
assign reg_r_dr = rx_fifo[rd_ptr];
assign reg_sr = {27'd0, frame_error, overrun, rx_full, rx_available, send_done};
always @(posedge clk) begin
  if (enqueue)
    rx_fifo[wr_ptr] <= rx_push ? rx_byte : pin_data;
end

always @(posedge clk or negedge rest) begin
  if (!rest) begin
    reg_rcv_count <= 0;
    rd_ptr <= 0;
    wr_ptr <= 0;
    pin_pending <= 0;
    pin_data <= 0;
    overrun <= 0;
    frame_error <= 0;
  end else begin
    if (pop) rd_ptr <= rd_ptr + 1'b1;
    if (enqueue) wr_ptr <= wr_ptr + 1'b1;
    case ({enqueue, pop})
      2'b10: reg_rcv_count <= reg_rcv_count + 1'b1;
      2'b01: reg_rcv_count <= reg_rcv_count - 1'b1;
      default: ;
    endcase

    if (clear_err && avl_s0.write_data[3]) overrun <= 0;
    if (clear_err && avl_s0.write_data[4]) frame_error <= 0;
    if (pin_stop && !rx_sync[1]) frame_error <= 1;
    if (take_pin) pin_pending <= 0;
    if (pin_done) begin
      if (pin_pending && !take_pin)
        overrun <= 1;
      else begin
        pin_data <= rx_shift;
        pin_pending <= 1;
      end
    end
    if (!space && (rx_push || pin_pending)) overrun <= 1;
  end
end

endmodule
