// One full raster, MMIO read latency, cursor wrapping, glyph edges and TMDS.
// Build with -d HDMI_SIM for the functional test or with Unisim + glbl for IO.
`timescale 1ns/1ps
module tb_hdmi;
    reg clk = 0, clk50 = 0, reset_n = 0, wr = 0, rd = 0;
    reg [13:0] addr = 0;
    reg [31:0] wdata = 0;
    wire [31:0] rdata;
    wire [3:0] hdmi_p, hdmi_n;
    always #12.5 clk = ~clk;
    always #10 clk50 = ~clk50;
    hdmi_text_console dut(.*);

    task automatic put(input [13:0] offset, input [31:0] data);
        @(negedge clk);
        wr = 1;
        addr = offset;
        wdata = data;
        @(negedge clk);
        wr = 0;
    endtask
    task automatic check(input [13:0] offset, input [31:0] expected);
        @(negedge clk);
        addr = offset;
        rd = 1;
        @(negedge clk);
        if (rdata !== expected) $fatal(1,"read %h expected %h got %h",offset,expected,rdata);
        rd = 0;
    endtask

    function automatic [7:0] decode(input [9:0] t);
        reg [7:0] q;
        begin
            q = t[9] ? ~t[7:0] : t[7:0];
            decode = {q[7:1] ^ q[6:0] ^ {7{!t[8]}}, q[0]};
        end
    endfunction
    function automatic [9:0] control(input [1:0] c);
        case (c)
            0: control = 10'h354;
            1: control = 10'h0ab;
            2: control = 10'h154;
            3: control = 10'h2ab;
        endcase
    endfunction

    integer x,y,dots;
    reg [23:0] previous;
    reg [2:0] ctrl;
    reg valid;
    time t0;
    initial begin
        repeat (4) @(negedge clk);
        reset_n = 1;
        put(14'h3008,8'h1e);
        check(14'h3008,8'h1e);
        put(14'h3000,1);
        check(14'h3000,1);
        repeat (2400) @(negedge clk);
        check(14'h3000,0);
        check(0,16'h1e20);
        check(14'h257c,16'h1e20);
        put(14'h3004,2399);
        put(14'h300c,"A");
        check(14'h3004,0);
        check(14'h257c,16'h1e41);
        put(14'h300c,"A");
        check(14'h3004,1);
        check(0,16'h1e41);
        put(4,16'h4020);
        check(4,16'h4020);
        check(14'h2580,0);

        // Scan stage latency is exactly three pixels from x/y to RGB.
        do @(negedge dut.pixel_clk); while ((dut.x !== 3) || (dut.y !== 0));
        t0 = $time;
        dots = 0;
        valid = 0;
        for (y=0; y<525; y=y+1) begin
            for (x=0; x<800; x=x+1) begin
                if (valid) begin
                    if (ctrl[2]) begin
                        if ({decode(dut.symbols[2]),decode(dut.symbols[1]),decode(dut.symbols[0])} !== previous)
                            $fatal(1,"TMDS payload at %d,%d",x,y);
                    end else if ({dut.symbols[2],dut.symbols[1],dut.symbols[0]} !==
                                 {10'h354,10'h354,control(ctrl[1:0])})
                        $fatal(1,"TMDS blanking at %d,%d",x,y);
                end
                valid = 1;
                ctrl = {x < 640 && y < 480, !(y>=490 && y<492), !(x>=656 && x<752)};
                if ({dut.de,dut.vs,dut.hs} !== ctrl) $fatal(1,"sync at %d,%d",x,y);
                previous = dut.rgb;
                if (!ctrl[2]) begin
                    if (previous !== 24'h0) $fatal(1,"blanking RGB");
                end else if ((x<8 && y<16) || (x>=632 && y>=464)) begin
                    if (previous === 24'hffff55) dots = dots + 1;
                    else if (previous !== 24'h0000aa) $fatal(1,"glyph palette");
                    // 'A' starts with a blank line, then row 00111000.
                    if ((y%16) <= 2 && previous !==
                        (((y%16) && (x%8)>=2 && (x%8)<=4) ? 24'hffff55 : 24'h0000aa))
                        $fatal(1,"glyph alignment at %d,%d",x,y);
                end else if (x>=8 && x<16 && y<16) begin
                    if (previous !== 24'haa0000) $fatal(1,"adjacent background");
                end else if (previous !== 24'h0000aa) $fatal(1,"clear at %d,%d",x,y);
                @(negedge dut.pixel_clk);
            end
        end
        // A has 18 pixels in the 5x7 source, doubled vertically, at both corners.
        if (dots != 72 || $time-t0 != 16800000) $fatal(1,"dots=%0d duration=%0d",dots,$time-t0);
        $display("HDMI PASS: 2400 cells, 800x525 frame, 640x480 active, 25 MHz, glyphs, RGB and TMDS");
        $finish;
    end
    initial #50000000 $fatal(1,"HDMI timeout");
endmodule
