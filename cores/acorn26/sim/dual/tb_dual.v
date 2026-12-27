// Bench (from the Vectrex core's sim/dual): HDMI and the A/V port together while the frame writer writes mode 23 into the shown buffer (D41).
// Real RTL: pix_layer, av_rgb, mig_arb / cpu_mem_bridge (ddr2_port.v), the command scheduler of ddr2_lean (mk_lean.py), acorn26_fbw fed by a mode 23 raster (1152 x 896, one dot a clock at
// 96.9 MHz, every frame the same dots). EVERY HDMI pixel of the picture and EVERY word av_rgb gets is compared.
//   +av=0/1/2  A/V off / RGB / S-Video      +std=1/2  A/V 50 / 60 Hz       +h50  HDMI 1080p50 (2640 clocks a line) instead of 1080p60 (2200)
//   +mach      the machine's memory port busy (+load=N: a new read in N of 256 free clocks, 16 by default)    +cpu  the RISC-V back to back on the DDR2
//   +canvas    the 640 x 512 canvas shown 2 x 2 instead (mode 27's picture stands still in it)       +menu  the host menu's 960 x 540 shown 2 x 2
//   +stall     the machine's port takes the whole DDR2 for 1700 clocks now and then: lines MUST be late; none may be shown wrong (PASS = 0 WRONG)
//   +frames=N  HDMI frames checked (default 4)
`timescale 1ps/1ps
`ifdef OLD
`define V_FIRST
`else
`define V_FIRST .v_first(v_first),
`endif
module tb_dual;
    reg cpu_clk = 0, ui_clk = 0, pix_clk = 0, sys_clk = 0;
    always #5000  cpu_clk = ~cpu_clk;
    always #6667  ui_clk  = ~ui_clk;
    always #3376  pix_clk = ~pix_clk;               // 148.1 MHz, as measured on the monitor
    always #15859 sys_clk = ~sys_clk;
    integer p_load = 16, p_av = 1, p_std = 2, p_frames = 4; reg p_h50, p_smth, p_canvas, p_menu, p_cpu, p_mach, p_stall;
    initial begin
        if (!$value$plusargs("av=%d", p_av)) p_av = 1;
        if (!$value$plusargs("std=%d", p_std)) p_std = 2;
        if (!$value$plusargs("frames=%d", p_frames)) p_frames = 4;
        if (!$value$plusargs("load=%d", p_load)) p_load = 16;
        p_h50 = $test$plusargs("h50"); p_smth = $test$plusargs("smooth"); p_canvas = $test$plusargs("canvas"); p_menu = $test$plusargs("menu"); p_cpu = $test$plusargs("cpu"); p_mach = $test$plusargs("mach"); p_stall = $test$plusargs("stall");
    end

    // ---------------------------------------------------------------- DDR2 and the arbiter
    localparam [31:0] SHOW = 32'h02600000;          // the writer's mode 23 picture
    wire ui_rst, calib;
    wire [26:0] app_addr; wire [2:0] app_cmd; wire app_en, app_rdy, app_wdf_wren, app_wdf_rdy;
    wire [127:0] app_wdf_data, app_rd_data; wire [15:0] app_wdf_mask; wire app_rd_data_valid;
    ddr2_lean mig (.ddr2_dq(), .ddr2_dqs_n(), .ddr2_dqs_p(), .ddr2_addr(), .ddr2_ba(), .ddr2_ras_n(), .ddr2_cas_n(), .ddr2_we_n(), .ddr2_ck_p(), .ddr2_ck_n(), .ddr2_cke(), .ddr2_cs_n(), .ddr2_dm(), .ddr2_odt(),
        .sys_clk_i(ui_clk), .sys_rst(1'b0), .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data), .app_wdf_end(1'b1), .app_wdf_mask(app_wdf_mask),
        .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_end(), .app_rd_data_valid(app_rd_data_valid), .ui_clk(), .ui_clk_sync_rst(ui_rst),
        .init_calib_complete(calib), .r_we(1'b0), .r_addr(4'd0), .r_wdata(32'd0), .r_rdata());
    wire [26:0] v_addr; wire [2:0] v_cmd; wire v_en, v_rdy, v_wdf_wren, v_valid, v_urgent, v_first; wire [127:0] v_wdf_data; wire [15:0] v_wdf_mask;
    wire [26:0] s_addr; wire [2:0] s_cmd; wire s_en; wire [127:0] s_data; wire e_rdy, e_valid;
    wire [26:0] e_addr = s_addr; wire [2:0] e_cmd = s_cmd; wire e_en = s_en && calib;
    wire [127:0] rd_data;
    reg        c_req = 0, c_rwn = 1; reg [25:0] c_addr = 0; reg c_open = 0; wire rack; wire [7:0] rack_tag, dack_tag;
    wire cpu_tgl, cpu_we; wire [25:0] cpu_addr; wire [31:0] cpu_wdata; wire [3:0] cpu_be; wire [2:0] done_tgl; wire [63:0] cl_rdata;
    cpu_mem_bridge br (.clk(cpu_clk), .rst(1'b0), .request(c_req), .tag(8'h21), .read_writen(c_rwn), .address(c_addr), .byte_en(4'h0), .wdata(32'h0), .rdata(), .rack(rack), .rack_tag(rack_tag),
        .dack_tag(dack_tag), .req_tgl(cpu_tgl), .a_addr(cpu_addr), .a_we(cpu_we), .a_wdata(cpu_wdata), .a_be(cpu_be), .done_tgl(done_tgl[0]), .done_rdata(cl_rdata[31:0]));
    reg [31:0] rnd = 32'h12345678;
    always @(posedge cpu_clk) rnd <= {rnd[30:0], rnd[31] ^ rnd[21] ^ rnd[1] ^ rnd[0]};
    reg hog = 0; integer hc = 0; reg mrq = 0; reg [31:0] mr = 32'h89ABCDEF; reg [26:0] m_ad = 27'h1000000; wire c_rdy;
    always @(posedge ui_clk) begin mr <= {mr[30:0], mr[31] ^ mr[21] ^ mr[1] ^ mr[0]}; if (!mrq || c_rdy) begin mrq <= p_mach && calib && (mr[7:0] < p_load); m_ad <= 27'h1000000 + {6'd0, mr[24:7], 3'd0}; end end
    always @(posedge ui_clk) if (p_stall && calib) begin hc <= (hc == 9100) ? 0 : hc + 1; hog <= hc < 1700; end
    time c_t0; real c_sum = 0; integer c_n = 0; time c_max = 0;
    always @(posedge cpu_clk) begin
        if (!c_open && p_cpu && calib) begin c_open <= 1; c_req <= 1; c_rwn <= rnd[1:0] != 0; c_addr <= {4'd0, rnd[23:2]} << 2; c_t0 = $time; end
        else if (c_open) begin
            if (rack && rack_tag == 8'h21) c_req <= 0;
            if ((c_rwn && dack_tag == 8'h21) || (!c_rwn && rack && rack_tag == 8'h21)) begin
                c_open <= 0; if (c_rwn) begin c_n = c_n + 1; c_sum = c_sum + ($time - c_t0) / 1000.0; if ($time - c_t0 > c_max) c_max = $time - c_t0; end end
        end
    end
    mig_arb arb (.ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
        .req_tgl({2'b00, cpu_tgl}), .addr({52'd0, cpu_addr}), .we({2'b00, cpu_we}), .wdata({64'd0, cpu_wdata}), .be({8'd0, cpu_be}), .done_tgl(done_tgl), .rdata(cl_rdata), .rdata_line(), .rline0(),
        .c_addr(hog ? 27'd0 : m_ad), .c_cmd(3'b001), .c_en(hog || mrq), .c_rdy(c_rdy), .c_wdf_data(128'd0), .c_wdf_mask(16'hFFFF), .c_wdf_wren(1'b0), .c_wdf_rdy(), .c_rd_data(rd_data), .c_rd_data_valid(),
        .v_addr(v_addr), .v_cmd(v_cmd), .v_en(v_en), .v_rdy(v_rdy), .v_wdf_data(v_wdf_data), .v_wdf_mask(v_wdf_mask), .v_wdf_wren(v_wdf_wren), .v_wdf_rdy(), .v_rd_data_valid(v_valid), .v_urgent(v_urgent), `V_FIRST
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(s_data), .e_wdf_mask(16'd0), .e_wdf_wren(e_en && e_cmd == 0), .e_rd_data_valid(e_valid), .ext_wr_tgl(),
        .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data), .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy),
        .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_data_valid));

    // ---------------------------------------------------------------- the pixel layer and the A/V scan-out
    localparam [31:0] SHOW2 = 32'h00800000;         // a still picture elsewhere
    integer W, H, OW, OH, X0, Y0;
    reg         p_we = 0; reg [11:0] p_addr = 0; reg [7:0] p_wdata = 0;
    reg [11:0] h = 0; reg [10:0] vv = 0;
    wire [11:0] XA = p_h50 ? 12'd720 : 12'd280; wire [11:0] HTM = XA + 12'd1919;
    always @(posedge pix_clk) begin
        h <= (h == HTM) ? 0 : h + 1;
        if (h == HTM) vv <= (vv == 1124) ? 0 : vv + 1;
    end
    wire [6:0] av_ctrl; wire [15:0] av_w, av_h, av_stride; wire [31:0] av_front, av_back; wire av_cfg, av_fr, av_bk;
    wire a_rq_tgl, a_rq_two, a_rq_pair, a_done_tgl, a_we_a, a_we_b; wire [26:4] a_rq_addr; wire [15:0] a_rq_stride; wire [7:0] a_rq_n; wire [8:0] a_wa; wire [127:0] a_wd;
    wire [23:0] o_rgb; wire o_de; wire [11:0] o_cx; wire [10:0] o_cy;
    localparam [23:0] BELOW = 24'h123456;                                                    // the picture under the layer: a line that was not fetched in time shows this
    pix_layer dut (.clk_sys(cpu_clk), .we(p_we), .re(1'b0), .addr(p_addr), .wdata(p_wdata), .rdata(), .ev_vsync(), .ev_flip(),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .v_addr(v_addr), .v_cmd(v_cmd), .v_en(v_en), .v_rdy(v_rdy), .v_wdf_data(v_wdf_data), .v_wdf_mask(v_wdf_mask), .v_wdf_wren(v_wdf_wren),
        .v_rd_data(rd_data), .v_rd_data_valid(v_valid), .v_urgent(v_urgent), `V_FIRST
        .av_ctrl(av_ctrl), .av_w(av_w), .av_h(av_h), .av_stride(av_stride), .av_front(av_front), .av_back(av_back), .av_cfg_tgl(av_cfg), .av_front_tgl(av_fr), .av_back_tgl(av_bk),
        .a_rq_tgl(a_rq_tgl), .a_rq_addr(a_rq_addr), .a_rq_stride(a_rq_stride), .a_rq_n(a_rq_n), .a_rq_two(a_rq_two), .a_rq_pair(a_rq_pair), .a_done_tgl(a_done_tgl), .a_we_a(a_we_a), .a_we_b(a_we_b), .a_wa(a_wa), .a_wd(a_wd),
`ifdef OLD
        .av_on(p_av == 1 || p_av == 2),
`endif
        .vclk(sys_clk), .pix(4'd0), .px(10'd0), .py(9'd0), .v60(1'b0),
        .clk(pix_clk), .ce(1'b1), .hact(12'd1920), .vact(11'd1080), .xact0(XA), .yact0(11'd45), .rgb_in(BELOW), .de_in(h >= XA && vv >= 45), .hs_in(1'b0), .vs_in(1'b0), .cx_in(h), .cy_in(vv),
        .rgb(o_rgb), .de(o_de), .hs(), .vs(), .cx(o_cx), .cy(o_cy));
    reg [8:0] pix_y = 0;
    av_rgb #(.AW(8)) avr (.cpu_clk(cpu_clk), .r_mode(p_av[1:0]), .r_std(p_std[1:0]), .r_col(2'd0), .r_ctrl(av_ctrl), .r_w(av_w), .r_h(av_h), .r_stride(av_stride), .r_front(av_front), .r_back(av_back),
        .cfg_tgl(av_cfg), .front_tgl(av_fr), .back_tgl(av_bk), .pix_y(pix_y), .vmode(2'd0), .a_rq_tgl(a_rq_tgl), .a_rq_addr(a_rq_addr), .a_rq_stride(a_rq_stride), .a_rq_n(a_rq_n), .a_rq_two(a_rq_two), .a_rq_pair(a_rq_pair),
        .a_done_tgl(a_done_tgl), .ui_clk(ui_clk), .a_we_a(a_we_a), .a_we_b(a_we_b), .a_wa(a_wa), .a_wd(a_wd), .clk(sys_clk), .r_o(), .g_o(), .b_o(), .syn_n(), .fb());

    // ---------------------------------------------------------------- the frame writer on a mode 23 raster: 1504 clocks a line, 940 lines, 68 Hz
    reg clk_v = 0; always #5159 clk_v = ~clk_v;
    integer vx = 0, vy = 0; reg vst = 0;
    always @(posedge clk_v) if (vst) begin vx <= (vx == 1503) ? 0 : vx + 1; if (vx == 1503) vy <= (vy == 939) ? 0 : vy + 1; end
    reg v_en1 = 0, v_vs = 0, v_dot = 0;
    always @(posedge clk_v) begin v_en1 <= vst && vy >= 30 && vy < 926 && vx >= 200 && vx < 1352; v_vs <= vy < 3; v_dot <= dotp(vx - 200, vy - 30); end
    wire [7:0] seq; wire [31:0] wframes; wire [15:0] wover, wskip;
    acorn26_fbw wr (.clk(clk_v), .rst(1'b0), .hold(1'b0), .ce(1'b1), .en(v_en1), .vs(v_vs), .mono(1'b1), .mono_dot(v_dot), .rgb565(16'd0), .geo(), .overruns(wover), .skipped(wskip),
        .fb_base(32'h01800000), .fb_stride(32'h00100000), .ui_clk(ui_clk), .ui_rst(ui_rst), .e_addr(s_addr), .e_cmd(s_cmd), .e_en(s_en), .e_rdy(e_rdy && calib),
        .e_wdf_data(s_data), .e_wdf_mask(), .e_wdf_wren(), .latest(), .seq(seq), .frames(wframes));
    function dotp(input integer x, input integer y); dotp = x[0] ^ x[3] ^ y[1] ^ y[4] ^ (x * 7 + y * 3 & 64 ? 1'b1 : 1'b0); endfunction

    // ---------------------------------------------------------------- the picture and the checks
    function [15:0] pat(input integer x, input integer y); integer t; begin t = x * 37 + y * 101; pat = {t[4:0] ^ x[4:0], y[5:0] ^ t[9:4], x[4:0] + y[4:0]}; end endfunction
    function [15:0] pic(input integer x, input integer y); pic = (p_canvas || p_menu) ? pat(x, y) : dotp(x, y) ? 16'hFFFF : 16'h0000; endfunction
    function [23:0] w8(input [15:0] f); w8 = {f[15:11], f[15:13], f[10:5], f[10:9], f[4:0], f[4:2]}; endfunction
    task wr32(input [11:0] ad, input [31:0] v); begin
        @(posedge cpu_clk); #1; p_we = 1; p_addr = ad; p_wdata = v[7:0]; @(posedge cpu_clk); #1; p_addr = ad + 1; p_wdata = v[15:8];
        @(posedge cpu_clk); #1; p_addr = ad + 2; p_wdata = v[23:16]; @(posedge cpu_clk); #1; p_addr = ad + 3; p_wdata = v[31:24]; @(posedge cpu_clk); #1; p_we = 0; repeat (20) @(posedge cpu_clk);
    end endtask
    integer x, y, k;
    reg on = 0;
    integer l_ok = 0, l_miss = 0, l_bad = 0, lx, ly, ne, nb, sc, fr = 0, npix = 0, run_miss = 0, max_run = 0;
    reg [23:0] want;
    always @(posedge pix_clk) if (on && o_de && o_cy >= 45 + Y0 && o_cy < 45 + Y0 + OH && o_cx >= XA + X0 && o_cx < XA + X0 + OW) begin
        lx = o_cx - XA - X0; ly = o_cy - 45 - Y0; sc = OW / W;
        if (lx == 0) begin ne = 0; nb = 0; end
        if (!(p_smth && sc != 1)) begin                                                        // (a doubled picture with smoothing is interpolated: only the missing lines are counted)
            want = w8(pic(lx / sc, ly / sc)); if (o_rgb != want) ne = ne + 1; end
        if (o_rgb == BELOW) nb = nb + 1;
        npix = npix + 1;
        if (lx == OW - 1) begin
            if (nb > OW / 2) begin l_miss = l_miss + 1; run_miss = run_miss + 1; if (run_miss > max_run) max_run = run_miss; end
            else begin run_miss = 0; if (ne != 0) l_bad = l_bad + 1; else l_ok = l_ok + 1; end
        end
    end
    // A/V: at the first pixel of every shown row, the row's line(s) must be in and equal to the memory
    reg [22:0] qa [0:1]; reg [22:0] qb [0:1]; reg [7:0] qn; reg q2; reg rq_d = 0;
    integer r_n = 0, r_late = 0, r_bad = 0, w; reg pr;
    integer u_t = 0, a_t0 = 0, a_max = 0, h_t0 = 0, h_max = 0; reg ad_d = 0, hd_d = 0, hr_d = 0, ar_d = 0;
    always @(posedge sys_clk) begin
        rq_d <= a_rq_tgl;
        if (rq_d != a_rq_tgl) begin qa[a_rq_pair] = a_rq_addr; qb[a_rq_pair] = a_rq_addr + {7'd0, a_rq_stride[15:4]}; qn = a_rq_n; q2 = a_rq_two; end
        if (on && avr.hc == avr.HA0 - 1 && avr.row_on) begin
            r_n = r_n + 1; pr = avr.lv[0]; nbw = 0;
            if (!(pr ? avr.ok1 : avr.ok0)) r_late = r_late + 1;
            else begin
                for (w = 0; w < qn; w = w + 1) begin
                    if (avr.lba[{pr, w[7:0]}] != mig.mem[qa[pr] + w[22:0]]) nbw = nbw + 1;
                    if (q2 && avr.lbb[{pr, w[7:0]}] != mig.mem[qb[pr] + w[22:0]]) nbw = nbw + 1;
                end
                if (nbw != 0) r_bad = r_bad + 1;
            end
        end
    end
    integer nbw;
    // longest fetch of an HDMI line and of an A/V request, in ui_clk (HDMI: from the request until the line is reported)
    always @(posedge ui_clk) begin
        u_t = u_t + 1;
        hr_d <= dut.rq_tgl; if (hr_d != dut.rq_tgl) h_t0 = u_t;
        hd_d <= dut.done_tgl; if (on && hd_d != dut.done_tgl && u_t - h_t0 > h_max) h_max = u_t - h_t0;
        ar_d <= a_rq_tgl; if (ar_d != a_rq_tgl) a_t0 = u_t;
        ad_d <= a_done_tgl; if (on && ad_d != a_done_tgl && u_t - a_t0 > a_max) a_max = u_t - a_t0;
    end
    reg [31:0] seq0; reg [15:0] ov0;
    initial begin
        #1;
        W = p_menu ? 960 : p_canvas ? 640 : 1152; H = p_menu ? 540 : p_canvas ? 512 : 896; OW = (p_menu || p_canvas) ? 2 * W : W; OH = (p_menu || p_canvas) ? 2 * H : H; X0 = (1920 - OW) / 2; Y0 = (1080 - OH) / 2;
        if (p_menu || p_canvas) for (y = 0; y < H; y = y + 1) for (x = 0; x < W; x = x + 8)
            for (k = 0; k < 8; k = k + 1) mig.mem[(SHOW2 + y * W * 2 + x * 2) >> 4][16*k +: 16] = pat(x + k, y);
        #2_000_000; vst = 1;
        wr32(12'h060, 32'd0); wr32(12'h090, {H[15:0], W[15:0]}); wr32(12'h094, W * 2); wr32(12'h098, {Y0[15:0], X0[15:0]}); wr32(12'h0A8, {OH[15:0], OW[15:0]}); wr32(12'h084, (p_menu || p_canvas) ? SHOW2 : SHOW);
        wr32(12'h080, p_smth ? 32'h43 : 32'h03);
        wait (vv == 1100); wait (vv == 0);
        wait (wframes >= (p_stall ? 12 : 2));                                                    // the picture is in the buffer (+stall: also the lines that were dropped once)
        wait (vv == 1100); wait (vv == 1); on = 1; seq0 = wframes; ov0 = wover;
        while (fr < p_frames) begin wait (vv == 1100); wait (vv == 1); fr = fr + 1; end
        on = 0;
        $display("HDMI %0d lines ok, %0d MISSING (longest run %0d), %0d WRONG | worst line fetch %0d of %0d ui_clk | A/V rows %0d, %0d LATE, %0d WRONG, worst %0d | writer %0d frames, %0d lines dropped%s",
            l_ok, l_miss, max_run, l_bad, h_max, (p_h50 ? 2640 : 2200) * 6752 / 13334 * (OH / H), r_n, r_late, r_bad, a_max, wframes - seq0, wover - ov0, "");
        if (p_cpu) $display("     CPU reads %0d, average %0d ns, worst %0d ns", c_n, $rtoi(c_sum / c_n), c_max / 1000);
        if (p_stall) begin if (l_miss != 0 && l_bad == 0 && r_bad == 0 && l_ok > 2 * l_miss) $display("tb_dual: PASS (stall)"); else $display("tb_dual: FAIL (stall)"); end
        else if (wover == ov0 && l_miss == 0 && l_bad == 0 && r_late == 0 && r_bad == 0 && l_ok != 0 && (p_av == 0 || r_n != 0)) $display("tb_dual: PASS"); else $display("tb_dual: FAIL");
        $finish;
    end
    initial begin #(64'd900_000_000_000); $display("tb_dual: TIMEOUT"); $finish; end
endmodule
