// acorn26_fbw bench: a VIDC-like raster (ce, en, vs, mono) -> frame writer -> DDR2 model with random back-pressure.
// Canvas 640 x 512 (D26). Frames are checked whole against a canvas built from the source content, only when the previous source frame had the same mode
// (the writer lays a frame out with the geometry measured in the frame before).
`timescale 1ns / 1ps
module tb;
    parameter integer NCHK = 2;                 // steady frames checked per case
    localparam integer COLS = 640, LINES = 512, WORDS = 80;
    localparam [31:0] BASE = 32'h01800000, STRIDE = 32'h00100000;
    localparam integer BUFB = COLS * LINES * 2;
    localparam integer TO = 150_000_000;        // ns per phase

    reg clk = 0, ui_clk = 0;
    always #5.1588 clk = ~clk;                  // 96.923 MHz
    initial begin #3.3; forever #6.1538 ui_clk = ~ui_clk; end   // 81.25 MHz
    reg rst = 0, ui_rst = 0, hold = 0;

    // ---------------------------------------------------------------- source
    // 1: mode 12, 2: mode 27, 3: mode 23 (mono), 4: 320 x 256, 5: 800 x 600, 6: 352 x 200 (the test picture's shape)
    function integer mW(input integer id);   case (id) 2: mW = 640; 3: mW = 1152; 4: mW = 320; 5: mW = 800; 6: mW = 352; default: mW = 640; endcase endfunction
    function integer mH(input integer id);   case (id) 2: mH = 480; 3: mH = 896;  5: mH = 600; 6: mH = 200; default: mH = 256; endcase endfunction
    function integer mDIV(input integer id); case (id) 3: mDIV = 1; 4: mDIV = 8; 5: mDIV = 2; default: mDIV = 4; endcase endfunction
    function integer mP(input integer id);   case (id) 2: mP = 3104; 3: mP = 1512; 5: mP = 2520; default: mP = 3880; endcase endfunction
    function integer mLB(input integer id);  case (id) 2: mLB = 165; 3: mLB = 100; 5: mLB = 200; default: mLB = 160; endcase endfunction
    // the expected placement, by hand (D26): output size, x offset in 16-byte words, top row, and geo's flags {mono, dblv, dblh, hdec, vdec}
    function integer mOW(input integer id);  case (id) 3: mOW = 1152; 5: mOW = 400; 6: mOW = 352; default: mOW = 640; endcase endfunction
    function integer mOH(input integer id);  case (id) 2: mOH = 480; 3: mOH = 896; 5: mOH = 300; 6: mOH = 400; default: mOH = 512; endcase endfunction
    function integer mX0(input integer id);  case (id) 3: mX0 = 0; 5: mX0 = 15; 6: mX0 = 18; default: mX0 = 0; endcase endfunction
    function integer mTOP(input integer id); case (id) 2: mTOP = 16; 3: mTOP = 0; 5: mTOP = 106; 6: mTOP = 56; default: mTOP = 0; endcase endfunction
    function [4:0] mFL(input integer id);    case (id) 1: mFL = 5'b01000; 3: mFL = 5'b10000; 4: mFL = 5'b01100; 5: mFL = 5'b00011; 6: mFL = 5'b01000; default: mFL = 5'b00000; endcase endfunction
    localparam integer VSL = 3, VB = 8, VE = 4;
    function dotf(input [31:0] f, input [31:0] s, input [31:0] x);
        dotf = x[0] ^ x[2] ^ x[5] ^ s[1] ^ f[0] ^ x[7];
    endfunction

    integer t = 100000, ln = 100000, nd = 0, fr = 0, cur = 1, pend = 1, mode_of [0:255];
    reg run = 0;
    reg ce = 0, en = 0, vs = 0;
    integer acc_ce = 0, t_n, ln_n, nd_n, fr_n, mid_n, ac_n, sl = 0;
    reg ce_n, en_n;
    wire mono = (cur == 3);
    wire [15:0] rgb565 = {sl[4:0], nd[5:0], fr[4:0]};
    wire mono_dot = dotf(fr, sl, nd);
    always @(posedge clk) begin
        if (!run) begin ce <= 0; en <= 0; vs <= 0; end
        else begin
            t_n = t + 1; ln_n = ln; fr_n = fr; mid_n = cur;
            if (t_n >= mP(cur)) begin
                t_n = 0; ln_n = ln + 1;
                if (ln_n >= VSL + VB + mH(cur) + VE) begin ln_n = 0; fr_n = fr + 1; mid_n = pend; mode_of[fr_n] = mid_n; end
            end
            nd_n = (t_n == 0) ? 0 : nd + ((en & ce) ? 1 : 0);
            if (mid_n == 3) begin
                ac_n = acc_ce + 96000;                       // one ce in 96.923 clocks / 96 : the NCO
                if (ac_n >= 96923) begin ce_n = 1; ac_n = ac_n - 96923; end else ce_n = 0;
            end else begin ac_n = 0; ce_n = (t_n % mDIV(mid_n)) == 0; end
            en_n = ln_n >= VSL + VB && ln_n < VSL + VB + mH(mid_n) && t_n >= mLB(mid_n) && nd_n < mW(mid_n);
            t <= t_n; ln <= ln_n; fr <= fr_n; cur <= mid_n; nd <= nd_n; acc_ce <= ac_n;
            ce <= ce_n; en <= en_n; vs <= ln_n < VSL; sl <= ln_n - (VSL + VB);
        end
    end

    // ---------------------------------------------------------------- DUT
    wire [31:0] geo; wire [15:0] overruns, skipped;
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en; reg e_rdy = 0; wire [127:0] e_wdf_data; wire [15:0] e_wdf_mask; wire e_wdf_wren;
    wire [7:0] latest, seq; wire [31:0] frames;
    acorn26_fbw #(.COLS(COLS), .LINES(LINES)) dut (
        .clk(clk), .rst(rst), .hold(hold), .ce(ce), .en(en), .vs(vs), .mono(mono), .mono_dot(mono_dot), .rgb565(rgb565),
        .geo(geo), .overruns(overruns), .skipped(skipped), .fb_base(BASE), .fb_stride(STRIDE),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy),
        .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .latest(latest), .seq(seq), .frames(frames));

    // ---------------------------------------------------------------- DDR2 model: 16-byte words of the 4 buffers, flat (index = (byte - BASE) / 16)
    reg [127:0] mem [0:262143];
    localparam [31:0] BASE2 = 32'h02600000; reg [127:0] mem2 [0:129023];     // mode 23's own picture, 1152 x 896
    integer big_w = 0;
    integer bad_w = 0, bad_cmd = 0, bad_stab = 0, n_w = 0, bad_mask = 0;
    integer seed = 1;
    initial if (!$value$plusargs("seed=%d", seed)) seed = 1;
    always @(negedge ui_clk) e_rdy <= ($urandom % 10) < 7;
    reg hold_p = 0; reg [26:0] a_p; reg [127:0] d_p;
    integer rel, bn, okw;
    always @(posedge ui_clk) begin
        if (hold_p && (!e_en || e_addr !== a_p || e_wdf_data !== d_p)) bad_stab = bad_stab + 1;
        hold_p <= e_en && !e_rdy; a_p <= e_addr; d_p <= e_wdf_data;
        if (e_en && e_rdy) begin
            n_w = n_w + 1;
            if (e_cmd != 0) bad_cmd = bad_cmd + 1;
            if (e_wdf_mask != 0 || !e_wdf_wren) bad_mask = bad_mask + 1;
            rel = {e_addr, 1'b0} - BASE;
            okw = 0;
            for (bn = 0; bn < 4; bn = bn + 1)
                if (rel >= bn * STRIDE && rel + 16 <= bn * STRIDE + BUFB && (rel % 16) == 0) okw = 1;
            if ({e_addr, 1'b0} >= BASE2 && {e_addr, 1'b0} < BASE2 + 1152 * 896 * 2) begin mem2[({e_addr, 1'b0} - BASE2) >> 4] = e_wdf_data; big_w = big_w + 1; end else if (okw) mem[rel >> 4] = e_wdf_data; else bad_w = bad_w + 1;
        end
    end

    // ---------------------------------------------------------------- which source frame went into which buffer
    integer cap_fr [0:3]; integer cap_big = 0; integer seq_bad = 0; reg [7:0] seq_q = 0, lat_q = 0;
    reg tg_p = 0;
    always @(posedge clk) begin
        if (dut.acc_tgl !== tg_p) begin if (dut.c_big) cap_big = fr; else cap_fr[dut.c_wb] = fr; end
        tg_p <= dut.acc_tgl;
    end

    // ---------------------------------------------------------------- the checker
    integer npub = 0, chk_m [0:7], errs = 0, case_errs = 0, mism;
    reg [31:0] seq_p = 0;
    reg [31:0] last_geo = 0;
    function [15:0] exp_px(input integer m, input integer f, input integer row, input integer col);
        integer r, sr, c, x; reg [4:0] fl;
        begin
            fl = mFL(m);
            r = row - mTOP(m); c = col - mX0(m) * 8;
            if (r < 0 || r >= mOH(m) || c < 0 || c >= mOW(m)) exp_px = 16'h0000;
            else begin
                sr = fl[3] ? r / 2 : fl[0] ? 2 * r : r;
                x = fl[2] ? c / 2 : fl[1] ? 2 * c : c;
                if (m == 3) exp_px = dotf(sr[0] == dut.f_odd ? f : f - 1, sr, x) ? 16'hFFFF : 16'h0000;
                else exp_px = {sr[4:0], x[5:0], f[4:0]};
            end
        end
    endfunction
    task check_buf(input integer wb, input integer f, input integer m);
        integer row, w, j;
        reg [127:0] e, g;
        begin
            mism = 0;
            for (row = 0; row < (m == 3 ? 896 : LINES); row = row + 1)
                for (w = 0; w < (m == 3 ? 144 : WORDS); w = w + 1) begin
                    g = m == 3 ? mem2[row * 144 + w] : mem[wb * (STRIDE / 16) + row * WORDS + w];
                    for (j = 0; j < 8; j = j + 1) e[16*j +: 16] = exp_px(m, f, row, w * 8 + j);
                    if (g !== e) begin
                        mism = mism + 1;
                        if (mism <= 3) $display("INFO   mismatch buf %0d row %0d word %0d: got %h exp %h", wb, row, w, g, e);
                    end
                end
        end
    endtask
    reg [31:0] egeo;
    integer pf, pm, pwb, gh, gw, last_m = 0;
    always @(posedge ui_clk) begin
        seq_p <= frames; seq_q <= seq; lat_q <= latest;
        if (dut.u_big && (seq !== seq_q || latest !== lat_q)) seq_bad = seq_bad + 1;       // mode 23 reports no buffer of the canvas
        if (frames !== seq_p) begin
            npub = npub + 1;
            pwb = latest[1:0]; pf = dut.u_big ? cap_big : cap_fr[pwb]; pm = mode_of[pf];
            if (pf >= 2 && mode_of[pf - 1] == pm && (pm != 3 || mode_of[pf - 2] == 3)) begin       // (mode 23: half the lines are the frame before's)
                gh = mH(pm); gw = mW(pm);
                egeo = {mFL(pm), 1'b0, gh[9:0], 5'd0, gw[10:0]};
                last_m = pm;
                last_geo = geo;
                if (geo !== egeo) begin errs = errs + 1; $display("INFO   geo %h expected %h (frame %0d)", geo, egeo, pf); end
                check_buf(pwb, pf, pm);
                if (mism != 0) begin errs = errs + 1; $display("INFO   frame %0d mode %0d: %0d words differ", pf, pm, mism); end
                chk_m[pm] = chk_m[pm] + 1;
            end
        end
    end

    // ---------------------------------------------------------------- the cases
    integer c0, e0, t0, ncase = 0, npub0, ov0;
    task phase(input integer m, input integer need);
        begin
            pend = m; chk_m[m] = 0; t0 = $time;
            while (chk_m[m] < need && ($time - t0) < TO) #50000;
            if (chk_m[m] < need) begin errs = errs + 1; $display("INFO   timeout in phase mode %0d: %0d of %0d frames checked", m, chk_m[m], need); end
        end
    endtask
    task finish_case(input [511:0] name);
        begin
            ncase = ncase + 1;
            if (frames !== npub) begin errs = errs + 1; $display("INFO   frames counter %0d, published %0d", frames, npub); end
            if (overruns != 0) begin errs = errs + 1; $display("INFO   overruns %0d", overruns); end
            if (bad_w + bad_cmd + bad_stab + bad_mask + seq_bad != 0) begin errs = errs + 1;
                $display("INFO   ddr2 port: %0d writes outside the buffers, %0d bad cmd, %0d e_ port unstable, %0d bad mask/wren", bad_w, bad_cmd, bad_stab, bad_mask); end
            if (errs == e0) $display("PASS case %0d %0s: published %0d frames (frames=%0d), geo=%h, out %0dx%0d x0=%0d words top=%0d, overruns=%0d skipped=%0d, writes=%0d", ncase, name, npub - npub0, frames, last_geo, mOW(last_m), mOH(last_m), mX0(last_m), mTOP(last_m), overruns, skipped, n_w);
            else $display("FAIL case %0d %0s", ncase, name);
            case_errs = errs;
        end
    endtask
    initial begin
        for (c0 = 0; c0 < 8; c0 = c0 + 1) chk_m[c0] = 0;
        for (c0 = 0; c0 < 256; c0 = c0 + 1) mode_of[c0] = 0;
        for (c0 = 0; c0 < 262144; c0 = c0 + 1) mem[c0] = {128{1'bx}};
        for (c0 = 0; c0 < 4; c0 = c0 + 1) cap_fr[c0] = 0;
        c0 = $urandom(seed);
        #100 rst = 1; ui_rst = 1; #100 rst = 0; ui_rst = 0; #100 run = 1;
        e0 = 0; npub0 = 0; phase(1, NCHK);  finish_case("mode 12 640x256 (line doubled)");
        e0 = errs; npub0 = npub; phase(2, NCHK);  finish_case("mode 27 640x480 (1:1)");
        e0 = errs; npub0 = npub; phase(3, NCHK);  finish_case("mode 23 1152x896 mono, NCO ce (1:1, its own picture)");
        e0 = errs; npub0 = npub; phase(4, NCHK);  finish_case("320x256 (pixel and line doubled)");
        e0 = errs; npub0 = npub; phase(5, NCHK);  finish_case("800x600 (halved)");
        e0 = errs; npub0 = npub; phase(6, NCHK);  finish_case("352x200 (line doubled)");
        e0 = errs; npub0 = npub; phase(1, 1); phase(2, NCHK); phase(3, NCHK); phase(4, NCHK); finish_case("mode change 12 -> 27 -> 23 -> 320 (no old pixel left)");
        if (errs == 0) $display("ALL PASS"); else $display("FAIL %0d error(s)", errs);
        $finish;
    end
    initial begin #2_000_000_000; $display("FAIL watchdog"); $finish; end
endmodule
