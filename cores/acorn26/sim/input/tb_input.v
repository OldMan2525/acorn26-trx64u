// S4 bench: the real IOC (rtl/src/ioc.v) with acorn26_kart and acorn26_cmos behind it. The "ARM" is a model of RISC OS's side: serial register + IRQ, the
// reset handshake, BACK / SMAK, and a bit-banged I2C master on the IOC's control register. Every event is compared with a list.
`timescale 1ns / 1ps
module tb_input;
    reg clk = 0, cpu = 0, rst = 1, hold = 0; always #11.905 clk = ~clk; always #5 cpu = ~cpu;
    integer errs = 0, i, n;
    // IOC bus
    reg we = 0, stb = 0; reg [6:2] adr = 0; reg [7:0] di = 0; wire [7:0] dout;
    wire [5:0] c_out; wire sda_i; wire [7:0] ko, ki; wire kos, kis;
    ioc u_ioc (.clkcpu(clk), .por(rst), .c_in({c_out[5:1], sda_i}), .c_out(c_out), .select(), .sext(), .fh(2'b00), .il(8'hFF), .ir(1'b0),
        .clk2m_en(), .clk7m_en(), .wb_we(we), .wb_stb(stb), .wb_cyc(stb), .wb_adr(adr), .wb_dat_i(di), .wb_dat_o(dout), .wb_bank(3'd0), .irq(), .firq(),
        .kbd_out_data(ko), .kbd_out_strobe(kos), .kbd_in_data(ki), .kbd_in_strobe(kis));
    reg [63:0] keys = 0; reg rk_we = 0; reg [7:0] rk = 0; wire room; reg [7:0] dx = 0, dy = 0; reg mt = 0; reg [2:0] mb = 0; wire [7:0] stat;
    acorn26_kart #(.GAP_US(20), .HRST_MS(1), .ACK_MS(2), .KTICK(8)) dut (.clk(clk), .rst(rst), .hold(hold), .arm_data(ko), .arm_stb(kos), .kbd_data(ki), .kbd_stb(kis),
        .keys(keys), .cpu_clk(cpu), .rk_we(rk_we), .rk_wdata(rk), .rk_room(room), .m_dx(dx), .m_dy(dy), .m_tgl(mt), .m_btn(mb), .stat(stat));
    reg [7:0] ca = 0, cw = 0; reg ct = 0; wire [7:0] cr, cc;
    acorn26_cmos cm (.clk(clk), .rst(rst), .scl(c_out[1]), .sda_o(c_out[0]), .sda_i(sda_i), .a_addr(ca), .a_wdata(cw), .a_tgl(ct), .a_rdata(cr), .cnt(cc));

    task wr(input [6:2] a, input [7:0] d); begin @(negedge clk); we = 1; stb = 1; adr = a; di = d; repeat (3) @(negedge clk); we = 0; stb = 0; @(negedge clk); end endtask
    task rd(input [6:2] a, output [7:0] d); begin @(negedge clk); we = 0; stb = 1; adr = a; repeat (3) @(negedge clk); d = dout; stb = 0; repeat (2) @(negedge clk); end endtask
    task ck(input ok, input [511:0] what); if (!ok) begin errs = errs + 1; $display("FAIL %0s at %0t", what, $time); end endtask

    // ---- the ARM: takes one byte, answers. got[] = the finished two-byte packets
    reg [15:0] got [0:255]; integer ng = 0; reg [7:0] b1; reg second = 0; reg [7:0] rb; reg live = 1; reg [7:0] ack = 8'h33; integer hrst = 0; reg [7:0] single = 0; reg mute = 0;
    reg busy = 0;
    always @(posedge clk) if (live && u_ioc.kbd_in_irq && !busy) begin
        busy = 1; rd(5'd1, rb); #3000;
        if (rb == 8'hFF) begin hrst = hrst + 1; second = 0; if (hs == 0) begin wr(5'd1, 8'hFF); hs = 1; end else begin wr(5'd1, 8'hFE); hs = 2; end end
        else if (rb == 8'hFE) begin wr(5'd1, 8'hFD); end
        else if (rb == 8'hFD) begin wr(5'd1, ack); hs = 0; end
        else if (rb == 8'h81 || rb[7:4] == 4'hE) single = rb;
        else if (mute) ;
        else if (!second) begin b1 = rb; second = 1; wr(5'd1, 8'h3F); end
        else begin got[ng] = {b1, rb}; ng = ng + 1; second = 0; wr(5'd1, ack); end
        busy = 0;
    end
    integer hs = 0;

    // expected events, compared at each settle
    reg [15:0] ex [0:63]; integer ne = 0;
    task dn(input [6:0] c); begin ex[ne] = {5'b11000, c[6:4], 4'hC, c[3:0]}; ne = ne + 1; end endtask
    task up(input [6:0] c); begin ex[ne] = {5'b11010, c[6:4], 4'hD, c[3:0]}; ne = ne + 1; end endtask
    task settle(input [511:0] what); begin
        #1500000; ck(ng == ne, {what, " count"});
        for (i = 0; i < ne && i < ng; i = i + 1) if (got[i] !== ex[i]) begin errs = errs + 1; $display("FAIL %0s event %0d: got %h want %h", what, i, got[i], ex[i]); end
        if (ng != ne) for (i = 0; i < ng; i = i + 1) $display("   got %h", got[i]);
        ng = 0; ne = 0;
    end endtask
    task key(input integer k, input v); begin keys[k] = v; #200000; end endtask
    task raw(input [7:0] c); begin @(posedge cpu); rk_we = 1; rk = c; @(posedge cpu); rk_we = 0; repeat (3) @(posedge cpu); end endtask
    task mouse(input signed [7:0] x, input signed [7:0] y); begin @(posedge cpu); dx = x; dy = y; mt = ~mt; #200; end endtask

    // ---- I2C master on c_out: b1 SCL, b0 SDA
    reg scl = 1, sda = 1; reg nak;
    task io; begin wr(5'd0, {6'h3F, scl, sda}); #4000; end endtask
    task i2start; begin sda = 1; io; scl = 1; io; sda = 0; io; scl = 0; io; end endtask
    task i2stop; begin sda = 0; io; scl = 1; io; sda = 1; io; end endtask
    task i2w(input [7:0] b); integer j; reg [7:0] v; begin
        for (j = 7; j >= 0; j = j - 1) begin sda = b[j]; io; scl = 1; io; scl = 0; io; end
        sda = 1; io; scl = 1; io; rd(5'd0, v); nak = v[0]; scl = 0; io; end endtask
    task i2r(output [7:0] b, input last); integer j; reg [7:0] v; begin
        sda = 1; io; for (j = 7; j >= 0; j = j - 1) begin scl = 1; io; rd(5'd0, v); b[j] = v[0]; scl = 0; io; end
        sda = last; io; scl = 1; io; scl = 0; io; sda = 1; io; end endtask
    task aw(input [7:0] a, input [7:0] d); begin @(posedge cpu); ca = a; #100; cw = d; ct = ~ct; #1000; end endtask
    task ar(input [7:0] a, output [7:0] d); begin @(posedge cpu); ca = a; #1000; d = cr; end endtask
    reg [7:0] v, v2;

    initial begin
        key(0, 1);                                     // DEL held from power-on
        repeat (20) @(negedge clk); live = 0; rst = 0; #3500000;       // nobody answers: HRST again and again
        live = 1; #2000000;
        ck(stat[4:0] == 5'b11011, "handshake, scan + mouse on"); ck(hrst >= 2, "HRST seen");
        dn(7'h1E); settle("DEL held at power-on");
        key(0, 0); up(7'h1E); settle("DEL up");
        // plain, and the quote: SHIFT kept, then the letter typed with the quote still down (rollover)
        key(10, 1); key(10, 0); dn(7'h3C); up(7'h3C); settle("a");
        key(15, 1); key(59, 1); key(15, 0); key(10, 1); key(59, 0); key(10, 0);
        dn(7'h4C); dn(7'h46); up(7'h4C); dn(7'h3C); up(7'h46); up(7'h3C); settle("quote then a");
        // SHIFT 7 = ': SHIFT goes up for it and comes back
        key(52, 1); key(24, 1); key(24, 0); key(52, 0);
        dn(7'h4C); up(7'h4C); dn(7'h46); up(7'h46); dn(7'h4C); up(7'h4C); settle("apostrophe");
        key(49, 1); key(49, 0); dn(7'h4C); dn(7'h18); up(7'h18); up(7'h4C); settle("star");
        key(61, 1); key(3, 1); key(61, 0); key(3, 0); dn(7'h0C); up(7'h0C); settle("C= F7 = F12, C= up first");
        key(61, 1); key(17, 1); key(17, 0); key(61, 0); settle("C= R nothing");
        key(63, 1); key(63, 0); dn(7'h00); up(7'h00); settle("Esc");
        // USB: order kept in a burst, GUI drops presses
        ck(room, "room"); raw(8'h4C); raw(8'h3C); raw(8'hBC); raw(8'hCC); dn(7'h4C); dn(7'h3C); up(7'h3C); up(7'h4C); settle("USB A");
        raw(8'h7F); raw(8'h0C); raw(8'h8C); raw(8'hFF); raw(8'h0C); raw(8'h8C); up(7'h0C); dn(7'h0C); up(7'h0C); settle("WIN F12 dropped, F12 sent");
        // hold: nothing lost, no time-out
        hold = 1; for (n = 0; n < 9; n = n + 1) raw(8'h11 + n); #500000; ck(!room, "no room at 9"); ck(ng == 0, "held"); #3000000; hold = 0;
        for (n = 0; n < 9; n = n + 1) dn(7'h11 + n); settle("after hold"); ck(room, "room again"); ck(stat[2:0] == 3, "idle");
        hold = 1; key(1, 1); key(9, 1); key(9, 0); hold = 0; key(10, 1); key(1, 0); key(10, 0); dn(7'h3C); up(7'h3C); settle("RETURN held over the menu's close");
        // mouse
        mouse(8'sd10, 8'sd3); ex[0] = {8'd10, 8'h7D}; ne = 1; settle("mouse 10,-3");
        mouse(-8'sd100, 8'sd0); ex[0] = {8'h41, 8'h00}; ex[1] = {8'h5B, 8'h00}; ne = 2; settle("mouse -100");
        mb = 3'b001; dn(7'h70); settle("Select"); mb = 3'b110; up(7'h70); dn(7'h72); dn(7'h71); settle("Adjust, Menu"); mb = 0; up(7'h72); up(7'h71); settle("up");
        // modes: scan off, mouse off, then on: the held key comes
        ack = 8'h30; wr(5'd1, 8'h30); key(10, 1); mouse(8'sd5, 8'sd0); raw(8'h20); settle("NACK: quiet");
        ack = 8'h33; wr(5'd1, 8'h33); #1500000; ck(ng == 3, "SMAK: key, USB key, mouse"); ng = 0; key(10, 0); up(7'h3C); settle("a up");
        wr(5'd1, 8'h20); #200000; ck(single == 8'h81, "KBID"); wr(5'd1, 8'h45); #200000; ck(single == 8'hE5, "PDAT");
        wr(5'd1, 8'h05); #100000; ck(stat[7:5] == 5, "LEDs"); wr(5'd1, 8'h22); ex[0] = 0; ne = 1; settle("RQMP");
        // no acknowledge: time-out, new handshake, still works
        mute = 1; key(10, 1); #3000000; mute = 0; second = 0; #3000000; ng = 0; key(10, 0); key(12, 1); key(12, 0); up(7'h3C); dn(7'h4E); up(7'h4E); settle("after the time-out");
        // the ARM resets the keyboard in the middle of everything
        key(10, 1); ng = 0; hs = 1; second = 0; wr(5'd1, 8'hFF); #2000000; dn(7'h3C); settle("held over an ARM reset"); key(10, 0); up(7'h3C); settle("up");

        // CMOS: the app fills it, the machine reads and writes it
        for (n = 0; n < 256; n = n + 1) aw(n, n ^ 8'h5A);
        ar(8'h77, v); ck(v == (8'h77 ^ 8'h5A), "app read back"); ck(cc == 0, "app writes do not count");
        i2start; i2w(8'hA0); ck(!nak, "ack"); i2w(8'h4E); ck(!nak, "ack a"); i2start; i2w(8'hA1); ck(!nak, "ack r");
        for (n = 0; n < 5; n = n + 1) begin i2r(v, n == 4); ck(v == ((8'h4E + n) ^ 8'h5A), "I2C read"); end i2stop;
        i2start; i2w(8'hA0); i2w(8'hC5); i2w(8'h85); ck(!nak, "ack w"); i2stop; ar(8'hC5, v); ck(v == 8'h85, "I2C write"); ck(cc == 1, "counted");
        i2start; i2w(8'hA0); i2w(8'hC5); i2w(8'h85); i2stop; ck(cc == 1, "same value: not counted");
        i2start; i2w(8'hA0); i2w(8'h02); i2w(8'h59); i2stop; ck(cc == 1, "clock registers: not counted"); ar(8'h02, v); ck(v == 8'h59, "clock written");
        i2start; i2w(8'hA2); ck(nak, "another chip: no ack"); i2stop;
        if (errs == 0) $display("ALL PASS"); else $display("%0d FAIL", errs); $finish;
    end
    initial begin #200000000; $display("FAIL time"); $finish; end
endmodule
