// S4 bench: acorn26_audio: a constant and a square input, both channels, the mute
`timescale 1ns / 1ps
module tb_audio;
    reg clk = 0, mclk = 0; always #11.905 clk = ~clk; always #40.69 mclk = ~mclk;
    reg signed [15:0] l = 16'sd31616, r = -16'sd1000; reg mute = 0; wire signed [23:0] ol, or_;
    acorn26_audio dut (.clk(clk), .in_l(l), .in_r(r), .mute(mute), .mclk(mclk), .out_l(ol), .out_r(or_));
    integer e = 0; task ck(input signed [23:0] g, input signed [31:0] w); if (g !== w[23:0]) begin e = e + 1; $display("FAIL got %0d want %0d", g, w); end endtask
    integer c0 = 0; reg q = 0; always @(posedge mclk) begin q <= dut.t[2] ^ dut.t[1]; if (q) c0 = c0 + 1; end
    initial begin
        #100000; ck(ol, 31616 * 875 * 75 / 256); ck(or_, -256348); // floor(-1000 * 875 * 75 / 256)
        l = -16'sd32768; r = 16'sd32767; #60000; ck(ol, -8388608); ck(or_, 8388607);
        mute = 1; #60000; ck(ol, 0); ck(or_, 0); c0 = 0; #1000000; if (c0 != 48) begin e = e + 1; $display("FAIL rate %0d", c0); end
        if (e == 0) $display("ALL PASS"); $finish;
    end
endmodule
