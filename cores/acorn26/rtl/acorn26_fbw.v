// SPDX-License-Identifier: GPL-3.0-or-later
// The frame writer of the Acorn Archimedes core (S3, D6/D7/D15): the VIDC's picture as an RGB565 canvas in the DDR2 for the host's pixel layer
// (mono/host/pix_layer.v), four buffers in a ring (the layer shows one, the app flips on the frame-done report).
//
// The canvas is COLS x LINES (640 x 512 since D26, shown 2 x 2 on HDMI; was 1152 x 896 at 1:1 in D23) and is fixed: the descriptor's [video] w and h,
// rows of COLS x 2 bytes back to back. Every frame the VIDC's shown area (VIDEO_EN: border and display, as MiSTer shows it; mode 23: the 1152 x 896 desktop) is put
// in its middle and every other row is written black, so a mode change leaves nothing of the old picture behind:
//   - geometry: measured from the stream, not computed from the VIDC registers (the result is the same, and mode 23's crop and the border are
//     included as the machine shows them): W = dots of the last shown line, H = shown lines, taken at the end of a frame (vs rising) and used for
//     the next frame. Readable as `geo` (app/gateware.toml vid.geom).
//   - doubling: a picture of at most LINES / 2 lines (the TV modes, 256 lines) is written with every line twice (rows 2k, 2k + 1); a picture of at most
//     COLS / 2 pixels (the 320-wide modes) with every pixel twice. So mode 12 (640 x 256) becomes 640 x 512, mode 13 (320 x 256) 640 x 512.
//   - halving (D26): a picture wider than COLS keeps every other pixel, one taller than LINES every other line
//     (the even ones). So 800 x 600 becomes 400 x 300. A picture between the two is written 1:1 (mode 27, 640 x 480).
//   - mode 23 at full size (D41): a frame that starts with `mono` high goes 1:1 into a picture of its own, COLS2 x LINES2 (1152 x 896) at BASE2, one buffer: no
//     halving. The even lines in one frame, the odd ones in the next: at full rate the writer, HDMI's and the A/V port's reads and the machine together ask for more than the
//     DDR2 gives, and lines were lost (sim/dual). One buffer, so each line stands until it is written again (34 times a second). No `latest` / `seq` (the canvas's page flips stay out of it), only `frames` counts. The app shows it as the descriptor's [alt_video] while geo b31 is set.
//   - mode 23 (mono = VIDC hires_mono): ONE dot per ce at ~96 MHz (D15); four dots are packed into one 4-pixel step, so the word logic moves at
//     24 MHz there; the dot is black or white (the VIDC's monochrome DAC).
//   - the picture's left edge is a whole 16-byte word (8 pixels): x offset = (COLS / 8 - words) / 2 words; a line that ends inside a word is padded
//     black. Pixels past COLS and lines past the canvas are dropped.
// A frame is captured when its first shown line starts and the previous frame is complete in the DDR2 (all its rows, picture and black); otherwise
// it is skipped (a source faster than the DDR2 side, e.g. a test raster at 97 Hz, simply loses frames). `hold` (Freeze) lets no new frame start,
// so the last complete one stays shown.
//
// What this file fixes: COLS a multiple of 8, 8 .. 2040 (an 8-bit word counter); LINES 1 .. 1023. Any other value stops the elaboration (the module
// acorn26_fbw_COLS_is_not_supported / _LINES_ does not exist). The line buffer holds two lines of up to 256 words (two RAMB36).
// Clocks: the source side runs in `clk` (clk_pix, 96.9 MHz), the DDR2 side in ui_clk (the host's e_ port); they meet through toggles.
`timescale 1ns / 1ps
module acorn26_fbw #(
    parameter integer COLS = 640,
    parameter integer LINES = 512,
    parameter integer COLS2 = 1152,         // mode 23's own picture
    parameter integer LINES2 = 896,
    parameter [31:0]  BASE2 = 32'h02600000  // DDR2 byte address: above the machine's RAM and ROM (app/desc.toml [alt_video] fb_base)
) (
    input  wire         clk,                // clk_pix
    input  wire         rst,                // clk: the clock's own reset (not the machine's)
    input  wire         hold,               // clk: start no new frame (Freeze)
    // the picture source (clk)
    input  wire         ce,                 // a pixel (mono = 0) or a dot (mono = 1)
    input  wire         en,                 // the shown area
    input  wire         vs,                 // vertical sync, high active: a frame ends at its rising edge
    input  wire         mono,               // mode 23: dots, rgb565 unused
    input  wire         mono_dot,
    input  wire [15:0]  rgb565,
    // what the writer sees (clk; the register block samples it)
    output reg  [31:0]  geo = 32'd0,        // b10:0 W (dots), b25:16 H (lines) of the frame being written; b27 vdec, b28 hdec, b29 dblh, b30 dblv, b31 mono
    output reg  [15:0]  overruns = 16'd0,   // lines the DDR2 side had not taken in time (dropped)
    output reg  [15:0]  skipped = 16'd0,    // frames not captured (the previous one was still being written)
    // quasi static, from the app (cpu_clk)
    input  wire [31:0]  fb_base,
    input  wire [31:0]  fb_stride,
    // ui_clk: the host's e_ port and the frame reports
    input  wire         ui_clk,
    input  wire         ui_rst,
    output reg  [26:0]  e_addr = 27'd0,
    output reg  [2:0]   e_cmd = 3'd0,
    output reg          e_en = 1'b0,
    input  wire         e_rdy,
    output reg  [127:0] e_wdf_data = 128'd0,
    output wire [15:0]  e_wdf_mask,
    output wire         e_wdf_wren,
    output reg  [7:0]   latest = 8'd0,      // b7 valid, b1:0 the buffer of the newest complete frame
    output reg  [7:0]   seq = 8'd0,
    output reg  [31:0]  frames = 32'd0      // complete frames written
);
    localparam integer WORDS = COLS / 8, WORDS2 = COLS2 / 8;
    generate
        if (COLS < 8 || COLS > 2040 || (COLS % 8) != 0 || COLS2 > 2040 || (COLS2 % 8) != 0) begin : bad_cols
            acorn26_fbw_COLS_is_not_supported cols_error ();
        end
        if (LINES < 1 || LINES > 1023 || LINES2 > 1023) begin : bad_lines
            acorn26_fbw_LINES_is_not_supported lines_error ();
        end
    endgenerate

    (* ram_style = "block" *) reg [127:0] lb [0:511];

    // ------------------------------------------------------------------ source side (clk)
    reg         en_q = 1'b0, vs_q = 1'b0;
    wire        en_rise = en & ~en_q, en_fall = ~en & en_q, vs_rise = vs & ~vs_q;
    // measurement
    reg [10:0]  mw = 11'd0, w_last = 11'd0, geo_w = 11'd0;
    reg [9:0]   mh = 10'd0, geo_h = 10'd0;
    // the frame being captured
    reg         cap_frame = 1'b0, cap_line = 1'b0, f_mono = 1'b0, f_dblh = 1'b0, f_hdec = 1'b0, f_vdec = 1'b0, hph = 1'b0;
    reg [9:0]   lk = 10'd0, f_cap = 10'd0;  // shown lines of this frame so far; lines to capture
    reg [127:0] acc = 128'd0;
    reg [2:0]   pk = 3'd0;
    reg [7:0]   grp = 8'd0;
    reg         half = 1'b0;
    reg [7:0]   f_wlim = WORDS;            // words of a line of this frame's picture
    reg         f_odd = 1'b0;              // mode 23: this frame writes the odd lines
    reg [1:0]   mcnt = 2'd0;
    reg [2:0]   mnib = 3'd0;               // the line's last three dots, the oldest in bit 0
    reg [1:0]   fcnt = 2'd0;
    // to the ui side
    reg         acc_tgl = 1'b0, ln_tgl = 1'b0, end_tgl = 1'b0;
    reg [9:0]   ln_row = 10'd0;
    reg [7:0]   ln_words = 8'd0;
    reg         ln_half = 1'b0;
    reg [1:0]   c_wb = 2'd0;                // the frame's buffer
    reg [9:0]   c_top = 10'd0, c_cap = 10'd0;
    reg [7:0]   c_xw0 = 8'd0;
    reg         c_dblv = 1'b0, c_big = 1'b0;
    wire        done_tgl, ack_tgl;
    (* ASYNC_REG = "TRUE" *) reg [1:0] done_s = 2'b00, ack_s = 2'b00;

    // the next frame's layout from the last frame's geometry. In two registered steps: the geometry changes at vs, the first line comes a vertical blanking later
    // (at least a line; the bench has 8), so the accept finds them settled.
    reg         mono_q = 1'b0, n_dblv = 1'b0, n_vdec = 1'b0, n_dblh = 1'b0, n_hdec = 1'b0;
    reg [11:0]  n_outc = COLS;
    reg [9:0]   n_cap = LINES;
    reg [7:0]   n_xw0 = 8'd0, n_wlim = WORDS;
    reg [9:0]   n_top = 10'd0;
    wire [11:0] n_outw = geo_w <= (COLS / 2) ? {geo_w, 1'b0} : geo_w > COLS ? {2'b0, geo_w[10:1]} : {1'b0, geo_w};
    wire        n_dv = geo_h != 10'd0 && geo_h <= (LINES / 2);
    wire [9:0]  n_lmax = n_dv ? (LINES >> 1) : LINES;
    wire [9:0]  n_hin = geo_h > LINES ? {1'b0, geo_h[9:1]} + geo_h[0] : geo_h;   // source lines kept
    wire [8:0]  n_words = n_outc[11:3] + (n_outc[2:0] != 3'd0);
    wire [10:0] n_rows = n_dblv ? {n_cap, 1'b0} : {1'b0, n_cap};
    wire [8:0]  n_xw = (WORDS - n_words) >> 1;
    wire [10:0] n_tp = (LINES - n_rows) >> 1;
    always @(posedge clk) begin
        mono_q <= mono;
        n_dblv <= !mono_q && n_dv;
        n_vdec <= !mono_q && geo_h > LINES;
        n_dblh <= !mono_q && geo_w != 11'd0 && geo_w <= (COLS / 2);
        n_hdec <= !mono_q && geo_w > COLS;
        n_outc <= (geo_w == 11'd0 || n_outw > COLS) ? COLS : n_outw;
        n_cap  <= mono_q ? ((geo_h == 10'd0 || geo_h > LINES2) ? LINES2 : geo_h) : (geo_h == 10'd0 || n_hin > n_lmax) ? n_lmax : n_hin;
        n_wlim <= mono_q ? WORDS2 : WORDS;
        n_xw0  <= mono_q ? 8'd0 : n_xw[7:0];
        n_top  <= mono_q ? 10'd0 : n_tp[9:0];
    end

    // A line start decides in its own clock (its first dot may come with it): *_c are this clock's values.
    wire        l_start = en_rise & ~vs_rise;
    wire        accept = l_start && lk == 10'd0 && !cap_frame && !hold && done_s[1] == acc_tgl;
    wire        lk_keep = f_mono ? (lk[0] == f_odd && lk < f_cap) : f_vdec ? (!lk[0] && lk[9:1] < f_cap) : lk < f_cap;      // halved lines: only the even ones
    wire        cap_c = l_start ? ((accept && !(mono_q && !f_odd)) || (cap_frame && lk_keep)) : cap_line;      // (accept: f_odd turns now, line 0 belongs to an even frame)
    wire        mono_c = accept ? mono_q : f_mono;
    wire        hdec_c = accept ? n_hdec : f_hdec;
    wire [7:0]  wlim_c = accept ? n_wlim : f_wlim;
    wire [2:0]  k = mono_c ? 3'd4 : (accept ? n_dblh : f_dblh) ? 3'd2 : 3'd1;
    wire        hph_c = l_start ? 1'b0 : hph;                                  // halved pixels: the step on every other pixel
    wire [2:0]  pk_c = l_start ? 3'd0 : pk;
    wire [7:0]  grp_c = l_start ? 8'd0 : grp;
    wire [1:0]  mcnt_c = l_start ? 2'd0 : mcnt;
    wire [127:0] acc_c = l_start ? 128'd0 : acc;
    // one step: k pixels into slots pk .. pk + k - 1 (k = 1, 2 or 4 from slot 0 of a line: no step crosses a word)
    wire        dot_in = ce & en & cap_c & mono_c;
    wire        px_in = ce & en & cap_c & ~mono_c;
    wire        step = ((dot_in && mcnt_c == 2'd3) || (px_in && !(hdec_c && hph_c))) && grp_c != wlim_c;
    wire [3:0]  dots4 = {mono_dot, mnib};               // bit 0 the leftmost dot
    reg [127:0] nacc;
    integer     i;
    always @* begin
        nacc = acc_c;
        for (i = 0; i < 8; i = i + 1)
            if (i >= pk_c && i < pk_c + k)
                nacc[16*i +: 16] = mono_c ? (dots4[i - pk_c] ? 16'hFFFF : 16'h0000) : rgb565;
    end
    wire        word_full = ({1'b0, pk_c} + {1'b0, k}) == 4'd8;
    // The line buffer has ONE write port (Vivado maps a RAM to block RAM only with one write statement; two made it 64 Kbit of flip-flops): a whole word
    // during the line, or the part word when the line ends (never in the same clock: a step needs en, a line end has en low).
    wire        lb_flush = en_fall && cap_line && pk != 3'd0 && grp != f_wlim;
    wire        lb_we = (step && word_full) || lb_flush;
    wire [8:0]  lb_wa = {half, lb_flush ? grp : grp_c};
    wire [127:0] lb_wd = lb_flush ? acc : nacc;
    always @(posedge clk) if (lb_we) lb[lb_wa] <= lb_wd;

    always @(posedge clk) begin
        en_q <= en; vs_q <= vs;
        done_s <= {done_s[0], done_tgl};
        ack_s <= {ack_s[0], ack_tgl};
        // geometry
        if (ce & en) mw <= (mw == 11'h7FF) ? mw : mw + 11'd1;
        if (en_rise) mw <= ce ? 11'd1 : 11'd0;
        if (en_fall) begin w_last <= mw; mh <= (mh == 10'h3FF) ? mh : mh + 10'd1; end
        // a line starts
        if (l_start) begin
            cap_line <= cap_c;
            pk <= 3'd0; grp <= 8'd0; acc <= 128'd0; mcnt <= 2'd0; hph <= 1'b0;
            if (accept) begin
                cap_frame <= 1'b1;
                acc_tgl <= ~acc_tgl;
                f_mono <= mono_q; f_wlim <= n_wlim; c_big <= mono_q; f_dblh <= n_dblh; f_cap <= n_cap; f_hdec <= n_hdec; f_vdec <= n_vdec;
                if (!mono_q) begin c_wb <= fcnt; fcnt <= fcnt + 2'd1; end
                f_odd <= ~f_odd;
                c_top <= n_top; c_cap <= n_cap; c_xw0 <= n_xw0; c_dblv <= n_dblv;
                geo <= {mono_q, n_dblv, n_dblh, n_hdec, n_vdec, 1'b0, geo_h, 5'd0, geo_w};
            end else if (lk == 10'd0 && !cap_frame) skipped <= skipped + 16'd1;
        end
        // mode 23: four dots make a step
        if (dot_in) begin mcnt <= mcnt_c + 2'd1; mnib <= {mono_dot, mnib[2:1]}; end
        if (px_in) hph <= ~hph_c;
        if (step) begin
            if (word_full) begin
                grp <= grp_c + 8'd1; pk <= 3'd0; acc <= 128'd0;
            end else begin
                acc <= nacc; pk <= pk_c + k;
            end
        end
        // a line ends: the part word, then the hand-over (dropped when the DDR2 side still has the line before)
        if (en_fall) begin
            lk <= (lk == 10'h3FF) ? lk : lk + 10'd1;
            if (cap_line) begin
                cap_line <= 1'b0;
                if (ack_s[1] != ln_tgl) overruns <= overruns + 16'd1;
                else begin
                    ln_tgl <= ~ln_tgl; ln_row <= f_vdec ? {1'b0, lk[9:1]} : lk; ln_half <= half;
                    ln_words <= grp + ((pk != 3'd0 && grp != f_wlim) ? 8'd1 : 8'd0);
                    half <= ~half;
                end
            end
        end
        // a frame ends (after the line end of the same clock, if any)
        if (vs_rise) begin
            if (mh != 10'd0 || en_fall) begin geo_w <= en_fall ? mw : w_last; geo_h <= mh + (en_fall ? 10'd1 : 10'd0); end
            mh <= 10'd0;
            lk <= 10'd0;
            if (cap_frame) end_tgl <= ~end_tgl;
            cap_frame <= 1'b0; cap_line <= 1'b0;
        end
        if (rst) begin cap_frame <= 1'b0; cap_line <= 1'b0; lk <= 10'd0; mh <= 10'd0; end
    end

    // ------------------------------------------------------------------ DDR2 side (ui_clk)
    (* ASYNC_REG = "TRUE" *) reg [2:0] acc_u = 3'd0, ln_u = 3'd0, end_u = 3'd0;
    reg         d_tgl = 1'b0, a_tgl = 1'b0;
    assign done_tgl = d_tgl;
    assign ack_tgl = a_tgl;
    // the registers cross from cpu_clk: a value counts when two samples in a row agree
    reg [31:0]  b_a = 32'd0, b_b = 32'd0, b_q = 32'h01800000;
    reg [31:0]  s_a = 32'd0, s_b = 32'd0, s_q = 32'h00200000;
    // the frame
    reg         active = 1'b0, ended = 1'b0, lpend = 1'b0;
    reg [1:0]   u_wb = 2'd0;
    reg [9:0]   u_top = 10'd0;
    reg [10:0]  u_pend = 11'd0;              // first row after the picture
    reg [7:0]   u_xw0 = 8'd0;
    reg         u_dblv = 1'b0, u_big = 1'b0;
    reg [7:0]   u_wlast = WORDS - 1;
    reg [10:0]  u_lines = LINES;
    reg [10:0]  brow = 11'd0;                // next black row to look at
    reg [26:0]  buf_w = 27'd0;
    // the row being written
    reg [10:0]  r_row = 11'd0;
    reg         r_line = 1'b0, r_second = 1'b0, r_half = 1'b0;
    reg [7:0]   r_words = 8'd0, w = 8'd0;
    reg [26:0]  row_w = 27'd0;
    reg [127:0] lb_q = 128'd0;
    reg [8:0]   rd_a = 9'd0;
    reg [2:0]   us = 3'd0;
    localparam U_IDLE = 3'd0, U_ROW = 3'd1, U_PRE = 3'd2, U_W = 3'd3, U_PUT = 3'd4;
    wire [26:0] base_w = b_q[27:1];
    wire [26:0] stride_w = s_q[27:1];
    wire [7:0]  lw = w - u_xw0;              // the line buffer word of canvas word w
    wire        in_pic = r_line && w >= u_xw0 && lw < r_words;
    wire [7:0]  lw1 = w + 8'd1 - u_xw0;
    assign e_wdf_mask = 16'h0000;
    assign e_wdf_wren = e_en & (e_cmd == 3'b000);
    wire [10:0] l_row = {1'b0, u_top} + (u_dblv ? {ln_row, 1'b0} : {1'b0, ln_row});
    wire        blank_due = active && brow < u_lines;
    wire        brow_pic = brow >= {1'b0, u_top} && brow < u_pend;

    always @(posedge ui_clk) lb_q <= lb[rd_a];

    always @(posedge ui_clk) begin
        acc_u <= {acc_u[1:0], acc_tgl};
        ln_u <= {ln_u[1:0], ln_tgl};
        end_u <= {end_u[1:0], end_tgl};
        b_a <= fb_base;   b_b <= b_a;   if (b_a == b_b) b_q <= b_b;
        s_a <= fb_stride; s_b <= s_a;   if (s_a == s_b) s_q <= s_b;
        // a new frame (the source side only starts one after d_tgl said the last is complete)
        if (acc_u[2] != acc_u[1]) begin
            active <= 1'b1; ended <= 1'b0; brow <= 11'd0;
            u_wb <= c_wb; u_top <= c_top; u_xw0 <= c_xw0; u_dblv <= c_dblv;
            u_big <= c_big; u_wlast <= c_big ? WORDS2 - 1 : WORDS - 1; u_lines <= c_big ? LINES2 : LINES;
            u_pend <= {1'b0, c_top} + (c_dblv ? {c_cap, 1'b0} : {1'b0, c_cap});
            buf_w <= c_big ? BASE2[27:1] : base_w + (c_wb == 2'd0 ? 27'd0 : c_wb == 2'd1 ? stride_w : c_wb == 2'd2 ? {stride_w[25:0], 1'b0} : {stride_w[25:0], 1'b0} + stride_w);
        end
        if (end_u[2] != end_u[1]) ended <= 1'b1;
        if (ln_u[2] != ln_u[1]) lpend <= 1'b1;
        if (ui_rst) begin
            us <= U_IDLE; e_en <= 1'b0; active <= 1'b0; lpend <= 1'b0;
            a_tgl <= ln_u[2]; d_tgl <= acc_u[2];
        end else case (us)
        U_IDLE: begin
            if (lpend) begin                                     // a picture line: its row (and the row below when doubled)
                lpend <= 1'b0;
                r_line <= 1'b1; r_second <= 1'b0; r_half <= ln_half; r_words <= ln_words;
                r_row <= l_row;
                if (l_row < u_lines) us <= U_ROW;
                else a_tgl <= ln_u[2];
            end else if (blank_due) begin                        // a black row, in the time the lines leave
                brow <= brow + 11'd1;
                if (!brow_pic) begin r_line <= 1'b0; r_row <= brow; us <= U_ROW; end
            end else if (active && ended && a_tgl == ln_u[2]) begin   // complete: publish it
                active <= 1'b0;
                if (!u_big) begin latest <= {1'b1, 5'd0, u_wb}; seq <= seq + 8'd1; end
                frames <= frames + 32'd1;
                d_tgl <= ~d_tgl;
            end
        end
        U_ROW: begin
            row_w <= u_big ? {16'd0, r_row} * COLS2 : {16'd0, r_row} * COLS;
            w <= 8'd0;
            rd_a <= {r_half, 8'd0 - u_xw0};
            us <= U_PRE;
        end
        U_PRE: us <= U_W;                                        // lb_q is word 0's next clock
        U_W: begin
            e_wdf_data <= in_pic ? lb_q : 128'd0;
            e_addr <= buf_w + row_w + {16'd0, w, 3'd0};
            e_cmd <= 3'b000;
            e_en <= 1'b1;
            rd_a <= {r_half, lw1};
            us <= U_PUT;
        end
        U_PUT: if (e_rdy) begin
            e_en <= 1'b0;
            if (w == u_wlast) begin
                if (r_line && u_dblv && !r_second && r_row + 11'd1 < u_lines) begin
                    r_second <= 1'b1; r_row <= r_row + 11'd1; us <= U_ROW;
                end else begin
                    if (r_line) a_tgl <= ln_u[2];
                    us <= U_IDLE;
                end
            end else begin
                w <= w + 8'd1;
                us <= U_W;                                       // rd_a was set a clock ago: lb_q holds word w + 1 now
            end
        end
        default: us <= U_IDLE;
        endcase
    end
endmodule
