// BX71 DVI-compatible output via J2. Only the dual-clock text RAM crosses
// between the host and pixel domains. The display runs through CPU resets.
`timescale 1ns/1ps
module hdmi_text_console #(
    parameter FONT_FILE = "hdmi_font.mem"
)(
    input wire clk, reset_n,
    input wire [13:0] addr,   // byte offset from 0x20000, 32-bit accesses
    input wire wr, rd,
    input wire [31:0] wdata,
    output wire [31:0] rdata,
    input wire clk50,
    output wire [3:0] hdmi_p, hdmi_n
);
    localparam [13:0] COMMAND=14'h3000, CURSOR=14'h3004, COLOUR=14'h3008, CHAR=14'h300c;
    localparam [11:0] LAST=2399;
    reg [11:0] cursor, clear_index;
    reg [7:0] attr;
    reg clearing, cell_read;
    reg [11:0] reg_out;
    wire direct = addr[13:2] <= LAST;
    wire [11:0] cpu_index = clearing ? clear_index : direct ? addr[13:2] : cursor;
    wire [15:0] cpu_data = clearing ? {attr,8'h20} : direct ? wdata[15:0] : {attr,wdata[7:0]};
    wire cpu_write = reset_n && (clearing || (wr && (direct || addr == CHAR)));

    always @(posedge clk) begin
        if (!reset_n) begin
            clearing <= 0;
            cursor <= 0;
            clear_index <= 0;
            attr <= 8'h07;
            reg_out <= 0;
            cell_read <= 0;
        end else begin
            cell_read <= rd && direct && !clearing;
            case (addr)
                COMMAND: reg_out <= {11'd0,clearing};
                CURSOR:  reg_out <= cursor;
                COLOUR:  reg_out <= {4'd0,attr};
                default: reg_out <= 0;
            endcase
            // Software polls COMMAND[0] before the next write.
            if (clearing) begin
                if (clear_index == LAST) clearing <= 0;
                else clear_index <= clear_index + 1'b1;
            end else if (wr) begin
                case (addr)
                    COMMAND: if (wdata[0]) begin
                        cursor <= 0;
                        clear_index <= 0;
                        clearing <= 1;
                    end
                    CURSOR: cursor <= (wdata <= LAST) ? wdata[11:0] : 12'd0;
                    COLOUR: attr <= wdata[7:0];
                    CHAR: cursor <= (cursor == LAST) ? 12'd0 : cursor + 1'b1;
                    default: ;
                endcase
            end
        end
    end

    (* ram_style="block" *) reg [15:0] cells [0:2399];
    (* rom_style="block" *) reg [7:0] glyphs [0:2047];
    integer i;
    initial begin
        for (i=0; i<2400; i=i+1) cells[i] = 16'h0720;
        $readmemh(FONT_FILE,glyphs);
    end
    reg [15:0] cpu_out;
    always @(posedge clk) begin
        if (cpu_write) cells[cpu_index] <= cpu_data;
        else if (rd && direct) cpu_out <= cells[cpu_index];
    end
    assign rdata = cell_read ? {16'd0,cpu_out} : {20'd0,reg_out};

    wire pixel_clk, locked;
`ifdef HDMI_SIM
    // Pixel-accurate functional simulation. No Unisim dependency in this mode.
    reg half_clk = 0;
    always @(posedge clk50) half_clk <= !half_clk;
    assign pixel_clk = half_clk;
    assign locked = 1'b1;
`else
    wire fb, feedback, pix_raw, fast_raw, bit_clk;
    // VCO = 50 MHz * 20 = 1 GHz. Both outputs use the same BUFG topology.
    PLLE2_BASE #(.CLKIN1_PERIOD(20.0), .CLKFBOUT_MULT(20), .DIVCLK_DIVIDE(1),
                  .CLKOUT0_DIVIDE(40), .CLKOUT1_DIVIDE(8)) pll (
        .CLKIN1(clk50), .CLKFBIN(feedback), .CLKFBOUT(fb), .CLKOUT0(pix_raw),
        .CLKOUT1(fast_raw), .PWRDWN(1'b0), .RST(1'b0), .LOCKED(locked));
    BUFG fb_buf(.I(fb), .O(feedback));
    BUFG pixel_buf(.I(pix_raw), .O(pixel_clk));
    BUFG serial_buf(.I(fast_raw), .O(bit_clk));
`endif

    (* ASYNC_REG="TRUE" *) reg [3:0] startup = 4'hf;
    always @(posedge pixel_clk or negedge locked)
        if (!locked) startup <= 4'hf;
        else startup <= {startup[2:0],1'b0};
    wire video_reset = startup[3];

    // 640 + 16 + 96 + 48 = 800; 480 + 10 + 2 + 33 = 525.
    reg [9:0] x, y;
    always @(posedge pixel_clk) begin
        if (video_reset) begin x <= 0; y <= 0; end
        else if (x == 799) begin
            x <= 0;
            y <= (y == 524) ? 10'd0 : y + 1'b1;
        end else x <= x + 1'b1;
    end
    wire visible = x < 640 && y < 480;
    wire hsync = !(x >= 656 && x < 752);
    wire vsync = !(y >= 490 && y < 492);
    wire [11:0] row_base = {1'b0,y[8:4],6'b0} + {3'b0,y[8:4],4'b0};
    wire [11:0] video_index = row_base + {5'd0,x[9:3]};
    reg [15:0] scan_cell;
    reg [7:0] glyph_row, scan_attr;
    reg [3:0] line0;
    reg [2:0] bit0, bit1, ctl0, ctl1;
    // Two synchronous memory reads; carry position and sync through both stages.
    always @(posedge pixel_clk) begin
        if (visible) scan_cell <= cells[video_index];
        line0 <= y[3:0];
        bit0 <= ~x[2:0];
        ctl0 <= {visible,vsync,hsync};
        glyph_row <= glyphs[{scan_cell[6:0],line0}];
        scan_attr <= scan_cell[15:8];
        bit1 <= bit0;
        ctl1 <= ctl0;
    end
    function automatic [23:0] palette(input [3:0] idx);
        reg [7:0] hi, lo;
        begin
            hi = idx[3] ? 8'hff : 8'haa;
            lo = idx[3] ? 8'h55 : 8'h00;
            palette = (idx == 6) ? 24'haa5500 :
                      {idx[2] ? hi : lo, idx[1] ? hi : lo, idx[0] ? hi : lo};
        end
    endfunction
    reg [23:0] rgb;
    reg de, vs, hs;
    always @(posedge pixel_clk) begin
        if (video_reset) begin
            rgb <= 0;
            {de,vs,hs} <= 3'b011;
        end else begin
            rgb <= ctl1[2] ? palette(glyph_row[bit1] ? scan_attr[3:0] : scan_attr[7:4]) : 0;
            {de,vs,hs} <= ctl1;
        end
    end

    wire [9:0] symbols [0:3];
    hdmi_tmds blue (pixel_clk, video_reset, de, {vs,hs}, rgb[7:0], symbols[0]);
    hdmi_tmds green(pixel_clk, video_reset, de, 2'b00, rgb[15:8], symbols[1]);
    hdmi_tmds red  (pixel_clk, video_reset, de, 2'b00, rgb[23:16], symbols[2]);
    assign symbols[3] = 10'b0000011111;
`ifdef HDMI_SIM
    assign hdmi_p = 0;
    assign hdmi_n = 4'hf;
`else
    genvar lane;
    generate for (lane=0; lane<4; lane=lane+1) begin : lanes
        hdmi_serialize ser(pixel_clk,bit_clk,video_reset,symbols[lane],hdmi_p[lane],hdmi_n[lane]);
    end endgenerate
`endif
endmodule

module hdmi_tmds(
    input wire clk, rst, de,
    input wire [1:0] ctl,
    input wire [7:0] data,
    output reg [9:0] symbol
);
    function automatic [3:0] count(input [7:0] value);
        integer k;
        begin
            count = 0;
            for (k=0;k<8;k=k+1) count = count + {3'd0,value[k]};
        end
    endfunction
    wire [3:0] ones = count(data);
    wire use_xnor = ones > 4 || (ones == 4 && !data[0]);
    reg [8:0] q;
    integer j;
    always @* begin
        q[0] = data[0];
        for (j=1;j<8;j=j+1) q[j] = q[j-1] ^ data[j] ^ use_xnor;
        q[8] = !use_xnor;
    end
    // Disparity is the number of ones minus zeros, reset in blanking.
    reg signed [5:0] disparity;
    wire signed [5:0] diff = $signed({1'b0,count(q[7:0]),1'b0}) - 6'sd8;
    always @(posedge clk) begin
        if (rst || !de) begin
            disparity <= 0;
            case (ctl)
                2'b00: symbol <= 10'b1101010100;
                2'b01: symbol <= 10'b0010101011;
                2'b10: symbol <= 10'b0101010100;
                2'b11: symbol <= 10'b1010101011;
            endcase
        end else if (disparity == 0 || diff == 0) begin
            symbol <= {~q[8],q[8],q[8] ? q[7:0] : ~q[7:0]};
            disparity <= q[8] ? disparity + diff : disparity - diff;
        end else if (disparity[5] == diff[5]) begin
            symbol <= {1'b1,q[8],~q[7:0]};
            disparity <= disparity - diff + (q[8] ? 6'sd2 : 6'sd0);
        end else begin
            symbol <= {1'b0,q};
            disparity <= disparity + diff - (q[8] ? 6'sd0 : 6'sd2);
        end
    end
endmodule

`ifndef HDMI_SIM
module hdmi_serialize(
    input wire pixel_clk, bit_clk, rst,
    input wire [9:0] word_in,
    output wire p, n
);
    wire shift1, shift2, serial;
    // 10 bits/pixel, LSB first. The cascaded slave supplies D9 and D10.
    OSERDESE2 #(.DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10),
                .SERDES_MODE("SLAVE"), .TRISTATE_WIDTH(1)) slave_ser (
        .CLK(bit_clk), .CLKDIV(pixel_clk), .RST(rst), .OCE(1'b1),
        .D1(1'b0), .D2(1'b0), .D3(word_in[8]), .D4(word_in[9]),
        .D5(1'b0), .D6(1'b0), .D7(1'b0), .D8(1'b0),
        .SHIFTIN1(1'b0), .SHIFTIN2(1'b0), .SHIFTOUT1(shift1), .SHIFTOUT2(shift2),
        .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0), .TCE(1'b0), .TBYTEIN(1'b0));
    OSERDESE2 #(.DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10),
                .SERDES_MODE("MASTER"), .TRISTATE_WIDTH(1)) master_ser (
        .CLK(bit_clk), .CLKDIV(pixel_clk), .RST(rst), .OCE(1'b1),
        .D1(word_in[0]), .D2(word_in[1]), .D3(word_in[2]), .D4(word_in[3]),
        .D5(word_in[4]), .D6(word_in[5]), .D7(word_in[6]), .D8(word_in[7]),
        .SHIFTIN1(shift1), .SHIFTIN2(shift2), .OQ(serial),
        .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0), .TCE(1'b0), .TBYTEIN(1'b0));
    OBUFDS #(.IOSTANDARD("TMDS_33")) tx (.I(serial),.O(p),.OB(n));
endmodule
`endif
