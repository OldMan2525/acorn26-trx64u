// SPDX-License-Identifier: GPL-3.0-or-later
// acorn26: the Archimedes' memory (4 MB RAM, 2 MB ROM) in the DDR2 through the host's real-time port c_* (S2, D4, D16).
// Written for this project; the shape follows MultiCore v0.3.2 cores/amiga1200/rtl/amiga_mem.v (line cache in block RAM in front of
// the c_* port, write-through, a FIFO to the ui_clk side), changed for MEMC's bus.
//
// MEMC's memory bus (archimedes_top MEM_*, as upstream's Archie_MiSTer sdram.v serves it), clk_sys:
//  - a cycle starts with stb & cyc; the address, we, sel and the write data are taken then (MEMC changes its address during a DMA
//    burst: they are latched here). A cycle with cyc low (MEMC's address error) is not answered, as upstream.
//  - read: always a 16-byte line, answered with four acks on four clocks in a row, the addressed word first and wrapping inside the
//    aligned line (SDRAM burst order). MEMC's own 4-word cache takes them (CPU) or the VIDC FIFOs (DMA).
//  - write: one 32-bit word with byte selects, one ack.
//  - after the last ack one clock without a new cycle (the a23 drops stb for a clock after every ack; MEMC's DMA load clears then).
//  - dma (MEMC mem_dma_o, acorn26 patch): 0 CPU, 1 video, 2 cursor, 3 sound.
// Address map (physical, MEMC caddr[23:2]): RAM 0x000000-0x3FFFFF, ROM 0x400000-0x5FFFFF; the window is 16 MB of DDR2 from BASE.
//
// Three read paths, one command FIFO (so the DDR2 sees reads and writes in the machine's order: no stale read after a write):
//  - CPU reads: a direct-mapped cache of 2048 lines x 16 bytes (32 KB, 16 byte lanes of 2K x 8 = 16 RAMB18), write-through.
//    A hit answers 3 clocks after stb (latch, RAM read, compare); a miss fetches the line and answers with it when it arrives
//    (~0.5 us). After every CPU read the next line is prefetched if it is not cached (one main-cache fill in flight at a time).
//  - video DMA: a stream buffer of 4 lines kept filled ahead of the request (sequential prefetch), so the VIDC FIFO (8 words,
//    asks at 4 free) never waits for the DDR2 while the screen is read in order; a request off the stream restarts it there.
//    Video lines do not enter the cache (a 100-300 KB screen per frame would evict the CPU's lines 50-70 times a second).
//  - cursor DMA: through the cache like the CPU (the pointer shape is 256 bytes, read every frame on display lines: it hits, so the
//    video FIFO never waits behind a cursor burst's DDR2 round trip); sound DMA: straight from the DDR2, not cached (its FIFO has time).
// Writes (CPU only) go to the DDR2 at once (posted, ack when the FIFO takes them), update a cached copy (byte lanes), update a
// stream line that holds the address, and mark a fill of the same line that is in flight as stale (it is not installed /
// fetched again: its read was ahead of the write in the DDR2 queue).
// The ui_clk side issues the commands to c_* (up to 4 reads outstanding, mig_arb's budget for this port), and returns read data
// with its tag through a second FIFO; clk_sys installs it. Only clk_sys touches the RAMs and the stream buffer.
// `flush` (machine reset, ROM load): the tags are cleared (2048 clocks) and fills that come back meanwhile are dropped.
// `cpu_wait` delays the answer to each CPU access by that many clocks (the CPU speed setting's pacer, D3; 0 = as fast as it goes).
`timescale 1ns / 1ps
module acorn26_mem #(
    parameter [26:0] BASE_W = 27'h1000000        // c_addr (16-bit words) of machine address 0: DDR2 byte 0x02000000
) (
    input  wire        clk,                       // clk_sys
    input  wire        rst,
    input  wire        flush,
    input  wire        hold,                      // take no new bus cycle (the machine's halt: the CPU and the DMA stop at their next access)
    input  wire [3:0]  cpu_wait,
    // MEMC memory bus
    input  wire        stb,
    input  wire        cyc,
    input  wire        we,
    input  wire [3:0]  sel,
    input  wire [23:2] adr,
    input  wire [31:0] wdat,
    input  wire [1:0]  dma,
    output reg         ack = 1'b0,
    output reg  [31:0] rdat = 32'd0,
    // statistics (clk)
    output reg  [31:0] st_rd = 32'd0,             // CPU line reads
    output reg  [31:0] st_miss = 32'd0,           // of them misses that waited for the DDR2
    output reg  [31:0] st_wr = 32'd0,
    output reg  [31:0] st_vrestart = 32'd0,       // video requests off the stream
    output reg  [31:0] st_vwait = 32'd0,          // clocks a video request waited
    output wire        quiet,                     // nothing under way here or on the ui side
    // DDR2 real-time port (ui_clk)
    input  wire        ui_clk,
    input  wire        ui_rst,
    output reg  [26:0] c_addr = 27'd0,
    output reg  [2:0]  c_cmd = 3'd0,
    output reg         c_en = 1'b0,
    input  wire        c_rdy,
    output reg  [127:0] c_wdf_data = 128'd0,
    output reg  [15:0] c_wdf_mask = 16'hFFFF,
    output reg         c_wdf_wren = 1'b0,
    input  wire        c_wdf_rdy,
    input  wire [127:0] c_rd_data,
    input  wire        c_rd_valid
);
    localparam IW = 11;                           // 2048 lines
    localparam TW = 20 - IW;                      // tag bits (line address [19:11])

    // read tags: [4:3] kind (0 main, 1 stream, 2 bypass), [2:1] stream slot, [0] unused; stream gen in [6:5]
    localparam K_MAIN = 2'd0, K_STRM = 2'd1, K_BYP = 2'd2;

    // ================================================================== clk_sys side
    // ---- the request
    localparam S_IDLE = 3'd0, S_RD = 3'd1, S_LOOK = 3'd2, S_WAIT = 3'd3, S_BEATS = 3'd4, S_GAP = 3'd5;
    reg [2:0]   st = S_IDLE;
    reg         r_we = 1'b0;
    reg [3:0]   r_sel = 4'd0;
    reg [19:0]  r_l = 20'd0;                      // line
    reg [1:0]   r_w = 2'd0;                       // word in the line
    reg [31:0]  r_d = 32'd0;
    reg [1:0]   r_k = 2'd0;                       // dma kind
    reg [3:0]   r_age = 4'd0;                     // pacer
    wire [IW-1:0] r_idx = r_l[IW-1:0];
    wire [19:0]   r_ln  = r_l + 20'd1;

    // ---- answer
    reg [127:0] o_line = 128'd0;
    reg [1:0]   o_w = 2'd0;
    reg [2:0]   o_n = 3'd0;

    // ---- tags: valid + TW bits, two copies (the line and the next one), one write port
    reg [TW:0]  tag_a [0:(1<<IW)-1];
    reg [TW:0]  tag_b [0:(1<<IW)-1];
    reg [TW:0]  tag_q = 0, tag_nq = 0;
    reg         tw_en = 1'b0;
    reg [IW-1:0] tw_idx = 0;
    reg [TW:0]  tw_val = 0;
    integer k;
    initial for (k = 0; k < (1<<IW); k = k + 1) begin tag_a[k] = 0; tag_b[k] = 0; end
    always @(posedge clk) begin
        if (tw_en) begin tag_a[tw_idx] <= tw_val; tag_b[tw_idx] <= tw_val; end
        tag_q  <= tag_a[r_idx];
        tag_nq <= tag_b[r_ln[IW-1:0]];
    end
    wire hit    = tag_q[TW]  & (tag_q[TW-1:0]  == r_l[19:IW]);
    wire nq_hit = tag_nq[TW] & (tag_nq[TW-1:0] == r_ln[19:IW]);

    // ---- data: 16 byte lanes; port A (lookup read, write hit) at r_idx, port B (install) at f_idx
    reg  [15:0] a_we = 16'd0;
    reg  [127:0] a_din = 128'd0;
    reg          b_we = 1'b0;
    reg  [IW-1:0] b_idx = 0;
    reg  [127:0] b_din = 128'd0;
    wire [127:0] data_q;
    genvar gl;
    generate for (gl = 0; gl < 16; gl = gl + 1) begin : lane
        (* ram_style = "block" *) reg [7:0] m [0:(1<<IW)-1];
        reg [7:0] q = 8'd0;
        always @(posedge clk) begin
            if (a_we[gl]) m[r_idx] <= a_din[8*gl +: 8];
            q <= m[r_idx];
        end
        always @(posedge clk) if (b_we) m[b_idx] <= b_din[8*gl +: 8];
        assign data_q[8*gl +: 8] = q;
    end endgenerate

    // ---- main fill bookkeeping
    reg         mf_on = 1'b0;                     // a main-cache fill is in flight
    reg [19:0]  mf_l = 20'd0;
    reg         mf_dirty = 1'b0;

    // ---- stream buffer
    reg  [3:0]  sv = 4'd0, sp = 4'd0, ss = 4'd0, sr = 4'd0;   // valid, pending, stale, reissue
    reg  [19:0] sl [0:3];
    reg  [1:0]  sg [0:3];
    reg  [127:0] sd [0:3];
    reg  [1:0]  gen = 2'd0;
    reg         sn_on = 1'b0;
    reg  [19:0] sn_l = 20'd0;
    initial for (k = 0; k < 4; k = k + 1) begin sl[k] = 0; sg[k] = 0; sd[k] = 0; end
    wire [3:0] s_match;
    generate for (gl = 0; gl < 4; gl = gl + 1) begin : sm
        assign s_match[gl] = (sv[gl] | sp[gl]) & (sl[gl] == r_l);
    end endgenerate
    wire [1:0] s_mi = s_match[0] ? 2'd0 : s_match[1] ? 2'd1 : s_match[2] ? 2'd2 : 2'd3;
    wire       s_ready = |(s_match & sv & ~sp);
    wire [3:0] s_free = ~(sv | sp);
    wire [1:0] s_fi = s_free[0] ? 2'd0 : s_free[1] ? 2'd1 : s_free[2] ? 2'd2 : 2'd3;
    wire [3:0] s_re = sr & sp;
    wire [1:0] s_ri = s_re[0] ? 2'd0 : s_re[1] ? 2'd1 : s_re[2] ? 2'd2 : 2'd3;

    // ---- command FIFO clk -> ui_clk: {we, tag[6:0], line[19:0], word[1:0], sel[3:0], data[31:0]} = 66 bits
    reg         cf_wr = 1'b0;
    reg  [65:0] cf_wd = 66'd0;
    wire        cf_full;
    wire [65:0] cf_rd_d;
    wire        cf_empty;
    reg         cf_rd = 1'b0;
    wire [3:0]  cf_wused;
    acorn26_afifo #(.W(66), .AW(3)) cmdf (
        .wclk(clk), .wrst(rst), .wr(cf_wr), .wdata(cf_wd), .full(cf_full), .wused(cf_wused),
        .rclk(ui_clk), .rrst(ui_rst), .rd(cf_rd), .rdata(cf_rd_d), .empty(cf_empty));
    function [65:0] c_read(input [6:0] tag, input [19:0] line);
        c_read = {1'b0, tag, line, 2'd0, 4'd0, 32'd0};
    endfunction

    // ---- fill FIFO ui_clk -> clk: {tag[6:0], line[127:0]}
    wire [134:0] ff_d;
    wire         ff_empty;
    reg          ff_rd = 1'b0;
    wire         ff_wfull;
    wire [3:0]   ff_wused;
    reg          ff_wr = 1'b0;
    reg  [134:0] ff_wd = 135'd0;
    acorn26_afifo #(.W(135), .AW(3)) fillf (
        .wclk(ui_clk), .wrst(ui_rst), .wr(ff_wr), .wdata(ff_wd), .full(ff_wfull), .wused(ff_wused),
        .rclk(clk), .rrst(rst), .rd(ff_rd), .rdata(ff_d), .empty(ff_empty));
    wire [6:0]   f_tag  = ff_d[134:128];
    wire [127:0] f_line = ff_d[127:0];

    // arrivals, registered for the request machine (one clock after the pop)
    reg          ar_main = 1'b0, ar_main_ok = 1'b0, ar_byp = 1'b0;
    reg  [127:0] ar_line = 128'd0;

    // flush
    reg  [IW:0]  fl_cnt = 0;
    wire         fl = flush | rst;
    reg          fl_run = 1'b0;
    wire         fl_busy = fl | fl_run;

    wire take = (st == S_IDLE) & stb & cyc & ~fl_busy & ~hold;
    // a pop's install reaches the RAMs one clock later (tw_en / b_we are registered): never in the clock a request is taken (its lookup reads
    // at the end of RD, the same edge), in RD / LOOK, nor while a write hit goes into port A
    wire pop_ok = ~ff_empty & ~take & (st != S_RD) & (st != S_LOOK) & (a_we == 16'd0);

    wire u_busy;
    (* ASYNC_REG = "TRUE" *) reg [1:0] u_busy_s = 2'b00;
    assign quiet = (st == S_IDLE) & ~mf_on & ~(|sp) & ff_empty & ~cf_wr & ~u_busy_s[1];
    // room in the command FIFO for one more, counting the write of this clock (cf_wr is registered)
    wire cf_room = ({1'b0, cf_wused} + {4'd0, cf_wr}) < 5'd7;

    always @(posedge clk) begin
        u_busy_s <= {u_busy_s[0], u_busy};
        ack <= 1'b0;
        tw_en <= 1'b0;
        a_we <= 16'd0;
        b_we <= 1'b0;
        cf_wr <= 1'b0;
        ff_rd <= 1'b0;
        ar_main <= 1'b0; ar_byp <= 1'b0;

        // ------------------------------------------------ arrivals (never while the lookup reads the RAMs)
        if (pop_ok && !ff_rd) begin
            ff_rd <= 1'b1;
            if (!fl_busy) case (f_tag[4:3])
            K_MAIN: if (mf_on) begin
                mf_on <= 1'b0;
                if (!mf_dirty) begin
                    tw_en <= 1'b1; tw_idx <= mf_l[IW-1:0]; tw_val <= {1'b1, mf_l[19:IW]};
                    b_we <= 1'b1; b_idx <= mf_l[IW-1:0]; b_din <= f_line;
                end
                ar_main <= 1'b1; ar_main_ok <= ~mf_dirty; ar_line <= f_line;
            end
            K_STRM: if (sp[f_tag[2:1]] && sg[f_tag[2:1]] == f_tag[6:5]) begin
                if (ss[f_tag[2:1]]) begin
                    ss[f_tag[2:1]] <= 1'b0; sr[f_tag[2:1]] <= 1'b1;           // a write met it on the way: fetch again
                end else begin
                    sp[f_tag[2:1]] <= 1'b0; sv[f_tag[2:1]] <= 1'b1; sd[f_tag[2:1]] <= f_line;
                end
            end
            default: begin ar_byp <= 1'b1; ar_line <= f_line; end
            endcase
        end

        // ------------------------------------------------ flush
        if (fl) begin
            fl_run <= 1'b1; fl_cnt <= 0;
        end
        if (fl_run && !fl) begin
            if (fl_cnt != (1<<IW)) begin
                fl_cnt <= fl_cnt + 1'b1;
                tw_en <= 1'b1; tw_idx <= fl_cnt[IW-1:0]; tw_val <= 0;
            end else begin
                fl_run <= 1'b0; fl_cnt <= 0;
            end
        end
        if (fl_busy) begin
            st <= S_IDLE; mf_on <= 1'b0; sv <= 4'd0; sp <= 4'd0; ss <= 4'd0; sr <= 4'd0; sn_on <= 1'b0;
        end else begin

        // ------------------------------------------------ the request machine
        if (st != S_IDLE && r_age != 4'hF) r_age <= r_age + 4'd1;
        case (st)
        S_IDLE: if (take) begin
            st <= S_RD;
            r_we <= we; r_sel <= sel; r_l <= adr[23:4]; r_w <= adr[3:2]; r_d <= wdat; r_k <= we ? 2'd0 : dma; r_age <= 4'd0;
        end
        S_RD: st <= S_LOOK;                       // the RAMs read r_idx; tag_q / data_q valid in LOOK
        S_LOOK: begin
            if (r_we) begin
                if (cf_room) begin
                    cf_wr <= 1'b1; cf_wd <= {1'b1, 7'd0, r_l, r_w, r_sel, r_d};
                    st_wr <= st_wr + 32'd1;
                    if (hit) begin
                        a_din <= {4{r_d}};
                        a_we <= {12'd0, r_sel} << {r_w, 2'b00};
                    end
                    if (mf_on && mf_l == r_l) mf_dirty <= 1'b1;
                    for (k = 0; k < 4; k = k + 1) if (s_match[k]) begin
                        if (sp[k]) ss[k] <= 1'b1;
                        else begin
                            if (r_sel[0]) sd[k][32*r_w +  0 +: 8] <= r_d[ 7: 0];
                            if (r_sel[1]) sd[k][32*r_w +  8 +: 8] <= r_d[15: 8];
                            if (r_sel[2]) sd[k][32*r_w + 16 +: 8] <= r_d[23:16];
                            if (r_sel[3]) sd[k][32*r_w + 24 +: 8] <= r_d[31:24];
                        end
                    end
                    ack <= 1'b1;
                    st <= S_GAP;
                end
            end else case (r_k)
            2'd0, 2'd2: if (r_k == 2'd2 || r_age >= cpu_wait) begin    // CPU (paced) and cursor DMA
                st_rd <= st_rd + 32'd1;
                if (hit) begin
                    o_line <= data_q; o_w <= r_w; o_n <= 3'd4; st <= S_BEATS;
                end else if (mf_on) begin
                    st <= S_WAIT;                 // a fill is in flight (the prefetch of this line, or another): wait for it
                end else if (cf_room) begin
                    cf_wr <= 1'b1; cf_wd <= c_read({2'd0, K_MAIN, 3'd0}, r_l);
                    mf_on <= 1'b1; mf_l <= r_l; mf_dirty <= 1'b0;
                    st_miss <= st_miss + 32'd1;
                    st <= S_WAIT;
                end
            end
            2'd1: begin
                if (s_ready) begin
                    o_line <= sd[s_mi]; o_w <= r_w; o_n <= 3'd4; st <= S_BEATS;
                    sv[s_mi] <= 1'b0;             // each line is read once by the video DMA
                end else begin
                    if (s_match == 4'd0) begin    // off the stream: start it here
                        gen <= gen + 2'd1; sv <= 4'd0; sp <= 4'd0; ss <= 4'd0; sr <= 4'd0;
                        sn_on <= 1'b1; sn_l <= r_l;
                        st_vrestart <= st_vrestart + 32'd1;
                    end
                    st <= S_WAIT;
                end
            end
            default: if (cf_room) begin
                cf_wr <= 1'b1; cf_wd <= c_read({2'd0, K_BYP, 3'd0}, r_l);
                st <= S_WAIT;
            end
            endcase
        end
        S_WAIT: begin
            case (r_k)
            2'd0, 2'd2: if (ar_main) begin
                if (ar_main_ok && mf_l == r_l) begin
                    o_line <= ar_line; o_w <= r_w; o_n <= 3'd4; st <= S_BEATS;
                end else st <= S_RD;              // another line came, or a stale one: look again
            end
            2'd1: begin
                st_vwait <= st_vwait + 32'd1;
                if (s_ready) begin
                    o_line <= sd[s_mi]; o_w <= r_w; o_n <= 3'd4; st <= S_BEATS;
                    sv[s_mi] <= 1'b0;
                end
            end
            default: if (ar_byp) begin
                o_line <= ar_line; o_w <= r_w; o_n <= 3'd4; st <= S_BEATS;
            end
            endcase
        end
        S_BEATS: begin
            ack <= 1'b1;
            rdat <= o_line[32*o_w +: 32];
            o_w <= o_w + 2'd1;
            o_n <= o_n - 3'd1;
            if (o_n == 3'd1) st <= S_GAP;
        end
        S_GAP: st <= S_IDLE;
        default: st <= S_IDLE;
        endcase

        // ------------------------------------------------ background pushes (never in LOOK, where the request pushes)
        if (st != S_LOOK && cf_room) begin
            if (|s_re) begin
                cf_wr <= 1'b1; cf_wd <= c_read({sg[s_ri], K_STRM, s_ri, 1'b0}, sl[s_ri]);
                sr[s_ri] <= 1'b0;
            end else if (sn_on && |s_free) begin
                cf_wr <= 1'b1; cf_wd <= c_read({gen, K_STRM, s_fi, 1'b0}, sn_l);
                sp[s_fi] <= 1'b1; sl[s_fi] <= sn_l; sg[s_fi] <= gen;
                sn_l <= sn_l + 20'd1;
            end else if (st == S_BEATS && o_n == 3'd4 && (r_k == 2'd0 || r_k == 2'd2) && !r_we && !mf_on && !nq_hit) begin
                // prefetch the CPU's next line
                cf_wr <= 1'b1; cf_wd <= c_read({2'd0, K_MAIN, 3'd0}, r_ln);
                mf_on <= 1'b1; mf_l <= r_ln; mf_dirty <= 1'b0;
            end
        end
        end
    end

    // ================================================================== ui_clk side
    // commands to c_* in order; up to 4 reads outstanding; their tags wait in a small FIFO for the data
    reg  [65:0] u_cmd = 66'd0;
    reg         u_have = 1'b0;
    reg  [2:0]  u_out = 3'd0;                     // reads outstanding
    reg  [6:0]  tq [0:7];
    reg  [2:0]  tq_w = 3'd0, tq_r = 3'd0;
    initial for (k = 0; k < 8; k = k + 1) tq[k] = 0;
    wire        u_is_wr = u_cmd[65];
    wire [19:0] u_l = u_cmd[57:38];
    wire [1:0]  u_w = u_cmd[37:36];
    wire [3:0]  u_sel = u_cmd[35:32];
    wire [31:0] u_d = u_cmd[31:0];
    // a read may go when fewer than 4 are out and the fill FIFO has room for all of them
    wire        u_rd_ok = (u_out < 3'd4) && ({1'b0, ff_wused} + {2'd0, u_out} + {4'd0, ff_wr} < 5'd7);
    assign u_busy = u_have | ~cf_empty | (u_out != 3'd0) | c_en | ff_wr;

    reg issue_rd;
    always @(posedge ui_clk) begin
        cf_rd <= 1'b0;
        ff_wr <= 1'b0;
        issue_rd = 1'b0;
        if (ui_rst) begin
            u_have <= 1'b0; c_en <= 1'b0; c_wdf_wren <= 1'b0; u_out <= 3'd0; tq_w <= 3'd0; tq_r <= 3'd0;
        end else begin
            // read data back, in order, with the tag its command left in tq
            if (c_rd_valid) begin
                ff_wr <= 1'b1; ff_wd <= {tq[tq_r], c_rd_data};
                tq_r <= tq_r + 3'd1;
            end
            if (!u_have) begin
                if (!cf_empty && !cf_rd) begin u_cmd <= cf_rd_d; cf_rd <= 1'b1; u_have <= 1'b1; end
            end else if (!c_en) begin
                if (u_is_wr || u_rd_ok) begin
                    c_en <= 1'b1;
                    c_addr <= BASE_W + {4'd0, u_l, 3'd0};
                    if (u_is_wr) begin
                        c_cmd <= 3'b000;
                        c_wdf_wren <= 1'b1;
                        c_wdf_data <= {4{u_d}};
                        c_wdf_mask <= ~({12'd0, u_sel} << {u_w, 2'b00});
                    end else begin
                        c_cmd <= 3'b001;
                        c_wdf_wren <= 1'b0;
                    end
                end
            end else if (c_rdy) begin
                c_en <= 1'b0; c_wdf_wren <= 1'b0; u_have <= 1'b0;
                if (!u_is_wr) begin tq[tq_w] <= u_cmd[64:58]; tq_w <= tq_w + 3'd1; issue_rd = 1'b1; end
            end
            u_out <= u_out + (issue_rd ? 3'd1 : 3'd0) - (c_rd_valid ? 3'd1 : 3'd0);
        end
    end
endmodule

// A small dual-clock FIFO (Gray-code pointers, two-flop synchronisers, distributed RAM), show-ahead read: rdata is the head while
// !empty; rd pops it. wused = entries as the write side sees them (an upper bound). Written for this project.
module acorn26_afifo #(parameter W = 8, parameter AW = 3) (
    input  wire         wclk,
    input  wire         wrst,
    input  wire         wr,
    input  wire [W-1:0] wdata,
    output wire         full,
    output wire [AW:0]  wused,
    input  wire         rclk,
    input  wire         rrst,
    input  wire         rd,
    output wire [W-1:0] rdata,
    output wire         empty
);
    (* ram_style = "distributed" *) reg [W-1:0] mem [0:(1<<AW)-1];
    reg  [AW:0] wb = 0, wg = 0, rb = 0, rg = 0;
    (* ASYNC_REG = "TRUE" *) reg [AW:0] rg_w1 = 0, rg_w2 = 0;
    (* ASYNC_REG = "TRUE" *) reg [AW:0] wg_r1 = 0, wg_r2 = 0;
    function [AW:0] g2b(input [AW:0] g);
        integer i;
        begin g2b[AW] = g[AW]; for (i = AW - 1; i >= 0; i = i - 1) g2b[i] = g2b[i+1] ^ g[i]; end
    endfunction
    wire [AW:0] wb_n = wb + 1'b1;
    wire [AW:0] rb_n = rb + 1'b1;
    wire [AW:0] rb_w = g2b(rg_w2);
    assign full  = (wg == {~rg_w2[AW:AW-1], rg_w2[AW-2:0]});
    assign wused = wb - rb_w;
    assign empty = (rg == wg_r2);
    assign rdata = mem[rb[AW-1:0]];
    always @(posedge wclk) begin
        rg_w1 <= rg; rg_w2 <= rg_w1;
        if (wrst) begin wb <= 0; wg <= 0; end
        else if (wr && !full) begin
            mem[wb[AW-1:0]] <= wdata;
            wb <= wb_n; wg <= wb_n ^ (wb_n >> 1);
        end
    end
    always @(posedge rclk) begin
        wg_r1 <= wg; wg_r2 <= wg_r1;
        if (rrst) begin rb <= 0; rg <= 0; end
        else if (rd && !empty) begin
            rb <= rb_n; rg <= rb_n ^ (rb_n >> 1);
        end
    end
endmodule
