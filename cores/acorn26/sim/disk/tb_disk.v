// S5 bench: the IDE podule (podule_ide.sv + acorn26_ata.v) and the floppy controller (fdc1772.sv) on acorn26_disk + acorn26_eport, a DDR2 model, and an
// "application" that answers the mailbox as coreapp's sectors.cc does. The IDE side does what the IDEFS 1.24 driver does (see D30); every word is compared.
`timescale 1ns / 1ps
module tb_disk;
    reg clk = 0, ui = 0, rst = 1; always #11.905 clk = ~clk; always #5 ui = ~ui;
    integer errs = 0; reg crst = 1, uirst = 1;
    task ck(input ok, input [639:0] w); if (!ok) begin errs = errs + 1; if (errs < 30) $display("FAIL %0s at %0t", w, $time); end endtask
    // podule bus
    reg sel = 0, we = 0; reg [13:2] adr = 0; reg [15:0] wd = 0; wire [15:0] rd;
    reg rwe = 0; reg [13:0] ra = 0; reg [7:0] rdt = 0;
    reg [1:0] hp = 0, ht = 0; reg [31:0] hs0 = 0, hs1 = 0;
    wire hr, hw, hu, ha, fa, bw; wire [31:0] hl; wire [7:0] ba; wire [15:0] bd, hdin, fdin;
    podule_ide pod (.clk(clk), .reset(rst), .cpu_sel(sel), .cpu_we(we), .cpu_adr(adr), .cpu_dat_i(wd), .cpu_dat_o(rd), .hdd_led(), .rom_we(rwe), .rom_a(ra), .rom_d(rdt),
        .hd_present(hp), .hd_tgl(ht), .hd_size0(hs0), .hd_size1(hs1), .hd_rd(hr), .hd_wr(hw), .hd_unit(hu), .hd_lba(hl), .hd_ack(ha), .sb_addr(ba), .sb_we(bw), .sb_dout(bd), .hd_din(hdin));
    // floppy controller
    reg c8 = 0; reg [2:0] dv8 = 0; always @(posedge clk) begin dv8 <= dv8 == 5 ? 0 : dv8 + 1; c8 <= dv8 == 5; end      // 7 MHz
    reg fsel = 0, frw = 1; reg [1:0] fad = 0; reg [7:0] fwd = 0; wire [7:0] frd; wire firq, fdrq; reg [3:0] fdrv = 4'hE; reg side = 1;
    wire [1:0] fm, frr, fww; wire [31:0] fsz, fl;
    fdc1772 #(.EXT_MOTOR(1'b1), .CLK_EN(16'd7000)) fdc (.clkcpu(clk), .clk8m_en(c8), .cpu_sel(fsel), .cpu_rw(frw), .cpu_addr(fad), .cpu_dout(frd), .cpu_din(fwd), .irq(firq), .drq(fdrq),
        .img_mounted(fm), .img_size(fsz), .img_wp(2'b00), .img_ds(1'b0), .sd_lba(fl), .sd_rd(frr), .sd_wr(fww), .sd_ack(fa), .sd_buff_addr(ba), .sd_dout(bd), .sd_din(fdin), .sd_dout_strobe(bw),
        .floppy_drive(fdrv[1:0]), .floppy_motor(1'b1), .floppy_side(side), .floppy_reset(1'b1), .floppy_step(), .floppy_ready());
    // service
    reg [1:0] fp = 0, ft = 0; wire dw; wire [7:0] dq; wire mt, mw, mu; wire [31:0] ml; wire [3:0] mg; reg dt = 0; reg [3:0] dg = 0;
    wire pv, pw, pr; wire [26:0] pa; wire [127:0] pd, prd;
    acorn26_disk dut (.clk(clk), .rst(crst), .f_rd(frr), .f_wr(fww), .f_lba(fl), .f_ack(fa), .f_din(fdin), .f_mounted(fm), .f_size(fsz), .h_rd(hr), .h_wr(hw), .h_unit(hu), .h_lba(hl), .h_ack(ha), .h_din(hdin),
        .b_addr(ba), .b_dout(bd), .b_we(bw), .fd_present(fp), .fd_tgl(ft), .dirty_we(dw), .dirty(dq), .mb_tgl(mt), .mb_we(mw), .mb_unit(mu), .mb_lba(ml), .mb_tag(mg), .mb_done_tgl(dt), .mb_done_tag(dg),
        .ui_clk(ui), .ui_rst(uirst), .p_valid(pv), .p_we(pw), .p_addr(pa), .p_data(pd), .p_ready(pr), .p_rdata(prd));
    // the frame writer's load on the port: bursts of writes to its own area
    reg av = 0; reg [26:0] aa = 27'h0C00000; wire ar; reg [7:0] an = 0;
    always @(posedge ui) if (!uirst) begin if (av && ar) begin aa <= {aa[26:20], aa[19:0] + 20'd8}; an <= an + 1; if (an == 79) begin av <= 0; an <= 0; end end else if (!av && ($random & 255) == 0) av <= 1; end
    wire [26:0] ea; wire [2:0] ec; wire en; reg erdy = 0; wire [127:0] ewd; wire ew; reg erv = 0; reg [127:0] erd = 0;
    acorn26_eport ep (.ui_clk(ui), .ui_rst(uirst), .a_valid(av), .a_addr(aa), .a_data({128{1'b1}}), .a_mask(16'd0), .a_ready(ar), .b_valid(pv), .b_we(pw), .b_addr(pa), .b_data(pd), .b_ready(pr), .b_rdata(prd),
        .e_addr(ea), .e_cmd(ec), .e_en(en), .e_rdy(erdy), .e_wdf_data(ewd), .e_wdf_mask(), .e_wdf_wren(ew), .e_rd_valid(erv), .rd_data(erd));
    // DDR2: 16 byte lines; floppy 0 / 1 and staging
    reg [127:0] fdm [0:1][0:51199]; reg [127:0] stg [0:31]; reg [26:0] q [0:15]; reg [7:0] qt [0:15]; reg [3:0] qw = 0, qr = 0; integer k; reg [7:0] now = 0; integer stray = 0;
    function [127:0] mrd(input [26:0] w); mrd = w[26:19] == 8'h1C ? fdm[0][w[18:3]] : w[26:19] == 8'h1D ? fdm[1][w[18:3]] : w[26:8] == 19'h0F000 ? stg[w[7:3]] : 128'hx; endfunction
    always @(posedge ui) begin
        now <= now + 1; erdy <= ($random & 3) != 0; erv <= 0;
        if (en && erdy) begin
            if (ec == 0) begin
                if (ea[26:19] == 8'h1C) fdm[0][ea[18:3]] <= ewd; else if (ea[26:19] == 8'h1D) fdm[1][ea[18:3]] <= ewd; else if (ea[26:8] == 19'h0F000) stg[ea[7:3]] <= ewd;
                else if (ea[26:20] != 7'h0C) stray = stray + 1;
            end else begin q[qw] <= ea; qt[qw] <= now + 20 + ($random & 15); qw <= qw + 1; end
        end
        if (qw != qr && $signed(now - qt[qr]) >= 0) begin erv <= 1; erd <= mrd(q[qr]); qr <= qr + 1; end
    end
    // the application: files of 4096 sectors, word w of sector s of unit u = pat(u, s, w)
    reg [15:0] file [0:1][0:1048575]; integer served = 0, dirtyn = 0; reg [7:0] dlast; reg hang = 0;
    function [15:0] pat(input integer u, input integer s, input integer w); pat = (s * 16'd257 + w * 16'd3 + u * 16'h1111 + 16'h5) ^ (w << 8); endfunction
    reg [2:0] ms = 0; integer j; reg [31:0] al; reg aw, au; reg [3:0] at;
    always @(posedge clk) ms <= {ms[1:0], mt};
    always @(posedge clk) if (ms[2] ^ ms[1]) begin : app
        al = ml; aw = mw; au = mu; at = mg; #(20000 + ($random & 32767)); if (hang) @(negedge hang);
        for (j = 0; j < 256; j = j + 1) if (aw) file[au][al * 256 + j] = stg[j >> 3][16 * (j & 7) +: 16]; else stg[j >> 3][16 * (j & 7) +: 16] = file[au][al * 256 + j];
        served = served + 1; dg = at; #50 dt = ~dt;
    end
    always @(posedge clk) if (dw) begin dirtyn = dirtyn + 1; dlast = dq; end

    // ---- the driver
    task pw16(input [13:2] a, input [15:0] d); begin @(negedge clk); sel = 1; we = 1; adr = a; wd = d; repeat (4) @(negedge clk); sel = 0; we = 0; repeat (4) @(negedge clk); end endtask
    task pr16(input [13:2] a, output [15:0] d); begin @(negedge clk); sel = 1; we = 0; adr = a; repeat (4) @(negedge clk); d = rd; sel = 0; repeat (4) @(negedge clk); end endtask
    localparam [13:2] R = 12'hA00; reg [15:0] v; reg [15:0] t;
    task wait_nb; integer n; begin n = 0; pr16(R + 7, v); while (v[7] && n < 200000) begin pr16(R + 7, v); n = n + 1; end ck(!v[7], "BSY for ever"); end endtask
    task chs(input integer n, input integer lba, input integer h, input integer s); integer c, hh; begin
        c = lba / (h * s); hh = (lba / s) % h; pw16(R + 3, 16'h0101 * (lba % s + 1)); pr16(R + 6, t); pw16(R + 6, 16'h0101 * ((t & 8'hF0) | hh)); pw16(R + 4, 16'h0101 * (c & 255)); pw16(R + 5, 16'h0101 * (c >> 8)); pw16(R + 2, 16'h0101 * n); end endtask
    task drive(input integer u, input integer h, input integer s); begin wait_nb; pw16(R + 6, u ? 16'hB0B0 : 16'hA0A0); pr16(R + 6, v); ck(v[7:0] == (u ? 8'hB0 : 8'hA0), "drive present");
        pw16(R + 2, 16'h0101 * s); pr16(R + 6, t); pw16(R + 6, 16'h0101 * (t | (h - 1))); pw16(R + 7, 16'h9191); wait_nb; end endtask
    task hread(input integer u, input integer lba, input integer n, input integer h, input integer s); integer x, y; begin
        chs(n, lba, h, s); pw16(R + 7, 16'h2020);
        for (x = 0; x < n; x = x + 1) begin
            pr16(R + 7, v); while (!v[3] && !v[0]) pr16(R + 7, v); ck(!v[0], "read ERR");
            for (y = 0; y < 256; y = y + 1) begin pr16(R, v); if (v !== file[u][(lba + x) * 256 + y]) begin ck(0, "read data"); end end
        end
        pr16(R + 7, v); ck(!v[3], "no DRQ after the last word"); wait_nb; ck(v[7:0] == 8'h50, "read status"); end endtask
    task hwrite(input integer u, input integer lba, input integer n, input integer h, input integer s, input [15:0] key); integer x, y; begin
        chs(n, lba, h, s); pw16(R + 7, 16'h3030);
        for (x = 0; x < n; x = x + 1) begin pr16(R + 7, v); while (!v[3] && !v[0]) pr16(R + 7, v); for (y = 0; y < 256; y = y + 1) pw16(R, key + x * 16'd999 + y); end
        wait_nb; ck(v[7:0] == 8'h50, "write status");
        for (x = 0; x < n; x = x + 1) for (y = 0; y < 256; y = y + 1) ck(file[u][(lba + x) * 256 + y] === ((key + x * 16'd999 + y) & 16'hFFFF), "written data"); end endtask
    // ---- the floppy controller's registers (0 command / status, 1 track, 2 sector, 3 data)
    task fw(input [1:0] a, input [7:0] d); begin @(negedge clk); fsel = 1; frw = 0; fad = a; fwd = d; repeat (4) @(negedge clk); fsel = 0; frw = 1; repeat (4) @(negedge clk); end endtask
    task fr(input [1:0] a, output [7:0] d); begin @(negedge clk); fsel = 1; frw = 1; fad = a; repeat (4) @(negedge clk); d = frd; fsel = 0; repeat (4) @(negedge clk); end endtask
    reg [7:0] b; reg [127:0] ln;
    task fread(input integer d, input integer trk, input integer sd, input integer sc); integer x, l; begin
        side = ~sd[0]; fdrv = d ? 4'hD : 4'hE; fw(3, trk); fw(0, 8'h18); while (!firq) @(posedge clk); fr(0, b); fw(2, sc); fw(0, 8'h88);
        x = 0; while (!firq) begin @(posedge clk); if (fdrq) begin fr(3, b); l = (trk * 10 + sd * 5 + sc) * 1024 + x; ln = fdm[d][l >> 4]; if (b !== ln[8 * (l & 15) +: 8]) ck(0, "floppy data"); x = x + 1; end end
        ck(x == 1024, "floppy bytes"); fr(0, b); ck((b & 8'h1C) == 0, "floppy status"); end endtask
    task fwrite(input integer d, input integer sc, input integer trk, input integer sd); integer x, l, bad; begin
        fw(2, sc); fw(0, 8'hA8); x = 0; while (!firq) begin @(posedge clk); if (fdrq) begin fw(3, x * 7 + 3); x = x + 1; end end
        ck(x == 1024, "floppy bytes written"); fr(0, b); ck((b & 8'h5C) == 0, "floppy write status"); #300000; bad = 0;
        for (x = 0; x < 1024; x = x + 1) begin l = (trk * 10 + sd * 5 + sc) * 1024 + x; ln = fdm[d][l >> 4]; if (ln[8 * (l & 15) +: 8] !== ((x * 7 + 3) & 255)) bad = bad + 1; end ck(bad == 0, "floppy sector in the DDR2");
        ck(dirtyn == 2 && dlast == ((d << 7) | (((trk * 10 + sd * 5 + sc) * 2) >> 4)), "dirty log"); end endtask

    // write track (D39): k-th byte of a track with `ns` sectors of 128 << sz bytes, numbers from `sb` on in steps of 2 (5: 0 2 4 1 3)
    integer wl; reg [127:0] keep;
    function [7:0] tb8(input integer k, input integer ns, input integer sz, input integer sb, input integer trk, input integer sd); integer i, r, len; begin
        len = 12 + 3 + 5 + 1 + 22 + 12 + 3 + 1 + (128 << sz) + 1 + 40; i = (k - 60) / len; r = (k - 60) % len; tb8 = 8'h4E;
        if (k >= 60 && i < ns) begin
            if (r < 12) tb8 = 0; else if (r < 15) tb8 = 8'hF5; else if (r == 15) tb8 = 8'hFE; else if (r == 16) tb8 = trk; else if (r == 17) tb8 = sd; else if (r == 18) tb8 = sb + (i * 2) % ns; else if (r == 19) tb8 = sz;
            else if (r == 20) tb8 = 8'hF7; else if (r < 43) tb8 = 8'h4E; else if (r < 55) tb8 = 0; else if (r < 58) tb8 = 8'hF5; else if (r == 58) tb8 = 8'hFB; else if (r < 59 + (128 << sz)) tb8 = (r * 3 + i) & 8'h7F;
            else if (r == 59 + (128 << sz)) tb8 = 8'hF7; end end endfunction
    task wtrack(input integer trk, input integer sd, input integer ns, input integer sz, input integer sb, input integer idt, input integer stop); integer done; realtime t0; begin
        side = ~sd[0]; fw(0, 8'hF8); wl = 0; done = 0; t0 = $realtime;
        while (!done) begin @(posedge clk); if (firq) done = 1; else if (fdrq) begin fw(3, tb8(wl, ns, sz, sb, idt, sd)); wl = wl + 1; if (wl == stop) begin #1000; fw(0, 8'hD0); done = 1; end end end
        if (!stop) begin ck(wl > 6200 && wl <= 6250, "track bytes"); ck($realtime - t0 > 195.0e6 && $realtime - t0 < 260.0e6, "track time"); fr(0, b); ck((b & 8'h5C) == 0, "write track status"); end #300000; end endtask
    task tcheck(input integer d, input integer trk, input integer sd, input integer from, input integer to); integer i, x, l, sc, bad; begin bad = 0;      // the i-th sector of the track from..to-1 in the DDR2
        for (i = from; i < to; i = i + 1) for (x = 0; x < 1024; x = x + 1) begin sc = (i * 2) % 5; l = (trk * 10 + sd * 5 + sc) * 1024 + x; ln = fdm[d][l >> 4]; if (ln[8 * (l & 15) +: 8] !== (((59 + x) * 3 + i) & 8'h7F)) bad = bad + 1; end
        ck(bad == 0, "formatted sectors"); end endtask
    reg [31:0] hs; task hash(input integer d); integer i; begin hs = 0; for (i = 0; i < 51200; i = i + 1) hs = (hs ^ fdm[d][i][31:0] ^ fdm[d][i][63:32] ^ fdm[d][i][95:64] ^ fdm[d][i][127:96]) * 32'h01000193; end endtask

    reg [31:0] h0; integer n, m, bn; reg unhang = 0, bg = 0, bgd = 0;
    always @(posedge unhang) begin #40000; hang = 0; end
    initial begin @(posedge bg); #60000000; for (bn = 0; bn < 12; bn = bn + 1) hread(0, 400 + bn * 5, 5, 16, 63); bgd = 1; end      // the hard disk while the floppy turns
    initial begin
        for (n = 0; n < 2; n = n + 1) for (m = 0; m < 1048576; m = m + 1) file[n][m] = pat(n, m >> 8, m & 255);
        for (n = 0; n < 51200; n = n + 1) begin fdm[0][n] = {4{n * 32'h01000193 + 32'd7}}; fdm[1][n] = {4{n * 32'h0BADF00D + 32'd9}}; end
        #1000 crst = 0; uirst = 0; #1000 rst = 0; #1000;
        pr16(0, v); ck(v[7:0] == 8'hFF, "no podule before its ROM");
        for (n = 0; n < 16384; n = n + 1) begin @(negedge clk); rwe = 1; ra = n; rdt = (n * 5) ^ (n >> 7); end @(negedge clk); rwe = 0;
        for (n = 0; n < 8; n = n + 1) begin pw16(12'h800, 16'h0101 * n); pr16(12'h123, v); ck(v[7:0] == ((((n * 2048 + 12'h123) * 5) ^ ((n * 2048 + 12'h123) >> 7)) & 255), "ROM page"); end
        pr16(R + 7, v); ck(v == 0, "absent: 0"); pw16(R + 6, 16'hA0A0); pr16(R + 6, v); ck(v[7:0] != 8'hA0, "absent: not there");
        hs0 = 4096; hp = 1; ht = 1; #20000; drive(0, 16, 63);
        // identify
        pw16(R + 7, 16'hECEC); pr16(R + 7, v); while (!v[3]) pr16(R + 7, v);
        for (n = 0; n < 256; n = n + 1) begin pr16(R, v); if (n == 1) ck(v == 4, "cylinders"); if (n == 3) ck(v == 16, "heads"); if (n == 6) ck(v == 63, "sectors"); if (n == 60) ck(v == 4096, "capacity"); if (n == 27) ck(v == "Ar", "model"); end wait_nb;
        hread(0, 0, 1, 16, 63); hread(0, 5, 9, 16, 63); hread(0, 1000, 20, 16, 63);
        drive(0, 4, 17); hread(0, 6, 1, 4, 17); hread(0, 60, 12, 4, 17); hwrite(0, 66, 7, 4, 17, 16'h4321); hread(0, 64, 12, 4, 17); hwrite(0, 4095, 1, 4, 17, 16'h0077);
        // beyond the image; unknown command; verify
        chs(2, 4095, 4, 17); pw16(R + 7, 16'h2020); wait_nb; ck(v[7:0] == 8'h51, "IDNF status"); pr16(R + 1, v); ck(v[7:0] == 8'h10, "IDNF");
        pw16(R + 7, 16'hC8C8); wait_nb; pr16(R + 1, v); ck(v[7:0] == 8'h04, "ABRT"); chs(9, 100, 4, 17); pw16(R + 7, 16'h4040); wait_nb; ck(v[7:0] == 8'h50, "verify");
        // the second drive
        pw16(R + 6, 16'hB0B0); pr16(R + 6, v); ck(v[7:0] != 8'hB0, "drive 1 absent"); pw16(R + 6, 16'hA0A0);
        hs1 = 2016; hp = 3; ht = 3; #60000; drive(1, 16, 63); hread(1, 2010, 6, 16, 63); hwrite(1, 3, 2, 16, 63, 16'h9999); drive(0, 16, 63); hread(0, 3, 2, 16, 63);
        // a reset while the application holds a request: the old answer must not reach the new command
        hang = 1; chs(4, 200, 16, 63); pw16(R + 7, 16'h2020); #50000; rst = 1; #2000; rst = 0; #2000; drive(0, 16, 63); chs(1, 300, 16, 63);
        unhang = 1; hread(0, 300, 1, 16, 63); hread(0, 301, 5, 16, 63);
        // floppies
        pw16(R + 6, 16'hA0A0); fp = 3; ft = 3; #5000; fdrv = 4'hE; fw(0, 8'h08); while (!firq) @(posedge clk); fr(0, b);
        bg = 1; fread(0, 1, 0, 3); fwrite(0, 2, 1, 0); fread(0, 1, 0, 2); while (!bgd) @(posedge clk);
        fdrv = 4'hD; fw(0, 8'h08); while (!firq) @(posedge clk); fr(0, b); fread(1, 0, 1, 4);
        // write track: the image's own layout, on both sides; the neighbours stay
        wtrack(0, 1, 5, 3, 0, 0, 0); tcheck(1, 0, 1, 0, 5); fread(1, 1, 0, 0); wtrack(1, 0, 5, 3, 0, 1, 0); tcheck(1, 1, 0, 0, 5); fread(1, 1, 1, 0); tcheck(1, 0, 1, 0, 5);
        // other layouts and another track's header change nothing
        hash(1); h0 = hs; wtrack(1, 1, 9, 2, 1, 1, 0); hash(1); wtrack(1, 1, 16, 1, 0, 1, 0); hash(1); ck(hs == h0, "DOS track stored nothing"); wtrack(1, 1, 5, 3, 0, 7, 0); hash(1); ck(hs == h0, "wrong track number stored nothing");
        fw(2, 0); fw(0, 8'h88); while (!firq) @(posedge clk); fr(0, b); ck(b[4], "a foreign track's sectors are not found");
        // a force interrupt right after a sector's last byte: that sector is whole, nothing else changed
        wtrack(1, 1, 5, 3, 0, 1, 60 + 1124 + 59 + 1024 + 1); tcheck(1, 1, 1, 0, 2); wtrack(1, 0, 5, 3, 0, 1, 0); fw(2, 0); fread(1, 1, 1, 1); fread(1, 1, 1, 3); fread(1, 0, 0, 2);
        ck(stray == 0, "writes outside"); $display("%0d mailbox sectors", served);
        if (errs == 0) $display("ALL PASS"); else $display("%0d FAIL", errs); $finish;
    end
    initial begin #6000000000.0 $display("FAIL time"); $finish; end
endmodule
