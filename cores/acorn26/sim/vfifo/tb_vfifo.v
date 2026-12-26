// The VIDC's video DMA channel (rtl/src/vidc/vidc_dmachannel.v as vidc.v instantiates it, FIFO_SIZE from run.sh) in mode 27 (640 x 480, 4 bpp: a byte every two
// cepix of 25.175 MHz while the line shows) against a memory whose bursts come after a random delay, every 64th after WORST ns. Every byte is compared
// with the count: an empty FIFO gives a 0 and moves the rest of the frame to the right (the shake of 2026-12-23).
`timescale 1ns / 1ps
module tb_vfifo;
    parameter SZ = 3; parameter integer WORST = 3000;
    reg cc = 0, cp = 0; always #11.905 cc = ~cc; always #5.159 cp = ~cp;
    reg fly = 1; reg [1:0] fs = 3; always @(posedge cc) fs <= {fs[0], fly};
    reg [31:0] acc = 0; reg ce = 0; always @(posedge cp) {ce, acc} <= {1'b0, acc} + 33'h0427E74B4;
    wire rq; reg ak = 0; reg [31:0] d; wire [7:0] q; reg [2:0] ph = 0; reg show = 0; wire dak = show & ph[0];
    vidc_dmachannel #(.FIFO_SIZE(SZ)) dut (.clkcpu(cc), .clkdev(cp), .cedev(ce), .rst_cpu(fs[1]), .rst_dev(fly), .ak(ak), .rq(rq), .cpu_data(d), .stall(1'b0), .dev_ak(dak), .dev_data(q));
    integer n = 0, nb = 0, dly, seed = 5, i; reg [7:0] w = 0;
    always begin : mem
        @(posedge cc); if (rq && !fs[1]) begin
            nb = nb + 1; dly = (nb % 64) == 0 ? WORST : 100 + ($random(seed) & 511); #(dly);
            for (i = 0; i < 4 && !fs[1]; i = i + 1) begin @(negedge cc); if (rq) begin ak = 1; d = {w + 8'd3, w + 8'd2, w + 8'd1, w}; w = w + 4; @(negedge cc); ak = 0; end end
            ak = 0; repeat (3) @(posedge cc);
        end
        if (fs[1]) w = 0;
    end
    integer x = 0, y = 0, bad = 0, badf = 0, f = 0; reg chk = 0; reg [7:0] e = 0; reg fb = 0;
    always @(posedge cp) if (ce) begin
        x <= x == 799 ? 0 : x + 1; if (x == 799) y <= y == 524 ? 0 : y + 1;
        fly <= y >= 480 && y < 500; show <= y < 480 && x < 640; ph <= x[2:0];
        chk <= dak; if (chk) begin if (q !== e) begin bad = bad + 1; fb = 1; end e = e + 1; end
        if (fly) begin e = 0; if (y == 485 && x == 0) begin f = f + 1; if (fb) badf = badf + 1; fb = 0; if (f == 6) begin
            $display("FIFO %0d words, worst delay %0d ns: %0d of 5 frames wrong", 1 << SZ, WORST, badf); $finish; end if (f == 1) begin badf = 0; bad = 0; end end end
    end
endmodule
