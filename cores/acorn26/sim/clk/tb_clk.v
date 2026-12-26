// acorn26_vce / acorn26_ace bench: the enable rates for every VIDC base clock / pixel select and mode 23, over 1 ms of sim clocks.
`timescale 1ns / 1ps
module tb;
    wire clk_sys, clk_pix, locked, rst_sys, rst_pix;
    acorn26_clocks c (.cpu_clk(1'b0), .rst_in(1'b0), .clk_sys(clk_sys), .clk_pix(clk_pix), .locked(locked), .rst_sys(rst_sys), .rst_pix(rst_pix));
    reg [1:0] base = 0, selp = 0; reg hires = 0;
    wire cepix, cevid, ceaud;
    acorn26_vce v (.clk_pix(clk_pix), .rst_pix(rst_pix), .baseclk(base), .selpix(selp), .hires_mono(hires), .cepix(cepix), .cevid(cevid));
    acorn26_ace a (.clk_sys(clk_sys), .baseclk(base), .ceaud(ceaud));
    integer np = 0, nv = 0, na = 0, i, bad = 0;
    always @(posedge clk_pix) begin np <= np + cepix; nv <= nv + cevid; end
    always @(posedge clk_sys) na <= na + ceaud;
    real want [0:15];
    task run(input [1:0] b, input [1:0] s, input h, input real wp, input real wv, input real wa);
        real fp, fv, fa;
        begin
            base = b; selp = s; hires = h; #20000;
            np = 0; nv = 0; na = 0; #1000000;
            fp = np / 1000.0; fv = nv / 1000.0; fa = na / 1000.0;   // per us = MHz
            $display("base %0d sel %0d hires %0d: cepix %0.4f MHz cevid %0.4f MHz ceaud %0.4f MHz", b, s, h, fp, fv, fa);
            if (fp < wp * 0.999 || fp > wp * 1.001 || fv < wv * 0.999 || fv > wv * 1.001 || fa < wa * 0.995 || fa > wa * 1.005) bad = bad + 1;
        end
    endtask
    initial begin
        @(negedge rst_pix);
        run(0,0,0, 8, 8, 1); run(0,1,0,12,12,1); run(0,2,0,16,16,1); run(0,3,0,24,24,1);
        run(1,0,0, 8.391666, 8.391666, 1.048958); run(1,3,0,25.175,25.175,1.048958);
        run(2,0,0,12,12,1.5); run(2,1,0,18,18,1.5); run(2,3,0,36,36,1.5); run(3,3,0,24,24,1);
        run(0,2,1,96,24,1);
        if (bad == 0) $display("PASS"); else $display("FAIL %0d", bad);
        $finish;
    end
endmodule
