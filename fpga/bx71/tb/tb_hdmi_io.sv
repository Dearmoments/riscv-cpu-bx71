// Unisim pin-level simulation. No HDMI_SIM define. Reassemble the four DDR
// lanes on the forwarded clock and check a full RGB test line.
`timescale 1ns/1ps
module tb_hdmi_io;
    reg clk50=0;
    always #10 clk50 = ~clk50;
    reg reset_n=0, wr=0;
    reg [13:0] addr=0;
    reg [31:0] data=0;
    wire [3:0] p,n;
    hdmi_text_console dut(
        .clk(clk50), .reset_n(reset_n), .addr(addr), .wr(wr), .rd(1'b0),
        .wdata(data), .rdata(), .clk50(clk50), .hdmi_p(p), .hdmi_n(n)
    );

    // Distinct channels expose swapped lanes and serializer bit order mistakes.
    initial begin
        repeat (12) @(negedge clk50);
        reset_n = 1;
        wr = 1;
        addr = 0; data = 16'h4020;
        @(negedge clk50); addr = 4; data = 16'h2020;
        @(negedge clk50); addr = 8; data = 16'h1020;
        @(negedge clk50); wr = 0;
    end
    function automatic [7:0] decode(input [9:0] t);
        reg [7:0] q;
        begin
            q = t[9] ? ~t[7:0] : t[7:0];
            decode = {q[7:1] ^ q[6:0] ^ {7{!t[8]}},q[0]};
        end
    endfunction
    reg [23:0] expected;
    reg [9:0] b,g,r,c;
    task automatic sample;
        integer i;
        @(posedge p[3]);
        #2;
        for (i=0; i<10; i=i+1) begin
            if (p !== ~n || ^p === 1'bx) $fatal(1,"differential lanes %b %b",p,n);
            {c[i],r[i],g[i],b[i]} = p;
            if (i != 9) #4;
        end
        if (c !== 10'b0000011111) $fatal(1,"forwarded clock %h",c);
    endtask

    integer x;
    time t0;
    initial begin
        wait (dut.locked && !dut.video_reset);
        repeat (32) @(posedge dut.pixel_clk);
        // Find a rising edge of active video. Red is control 00 in blanking.
        do sample(); while (r != 10'h354);
        do sample(); while (r == 10'h354);
        t0 = $time;
        for (x=0; x<800; x=x+1) begin
            if (x<640) begin
                expected = x<8 ? 24'haa0000 : x<16 ? 24'h00aa00 : x<24 ? 24'h0000aa : 24'd0;
                if ({decode(r),decode(g),decode(b)} !== expected)
                    $fatal(1,"RGB x=%d R=%h G=%h B=%h",x,r,g,b);
            end else if ({r,g,b} !== {10'h354,10'h354,(x>=656 && x<752) ? 10'h154 : 10'h2ab})
                $fatal(1,"blanking x=%d R=%h G=%h B=%h",x,r,g,b);
            sample();
        end
        if (r == 10'h354 || $time-t0 != 32000) $fatal(1,"line period %d",$time-t0);
        $display("HDMI IO PASS: PLL, 4 differential pairs, 250 Mb/s DDR, 800 serialized symbols/lane, 32 us line");
        $finish;
    end
    initial #200000 $fatal(1,"HDMI IO timeout");
endmodule
