#!/usr/bin/env python3
"""Make the 1152-wide pixel layer bench from the tree's host/sim/pixlayer/tb_pixlayer.v (Alex's file is not modified):  mk_tb.py <tree> <out.v>
Edits (each must match exactly once, else stop). After Alex's frames (FMT2=0 only) two more phases with a 1152 x 896 RGB565 source (stride 2304) in a buffer at
0x080000 (BUF0's place: the layer shows BUF1 by then), filled by the tb; each is checked by its own model over every output pixel of one full frame, Alex's check is
off while they run (reg mine):
  P1152n: PX_OSIZE 1152 x 896 (scale 1) at (150, 50), smoothing off: output (x, y) = source (floor(x W / OW), floor(y H / OH)), exact; one frame is skipped first
          (the flip to the new buffer and the new geometry are written together).
  P1388s: PX_OSIZE 1388 x 1080 at (150, 0), smoothing on (PX_CTRL b6): horizontal bilinear (weights = the fraction of the position, per channel rounded to nearest,
          within 1 LSB as host/sim/pixscale/model.py), vertical nearest (W > 1024: the edit turns vertical smoothing off).
Lines wholly missing (underruns) are counted and reported with PX_STATUS's underrun delta (information, not a failure); a wrong pixel or a part-shown line fails."""
import sys, os
tree, out = sys.argv[1], sys.argv[2]
t = open(os.path.join(tree, "host/sim/pixlayer/tb_pixlayer.v"), encoding="utf-8").read()

def r1(old, new):
    global t
    n = t.count(old)
    if n != 1:
        sys.exit("mk_tb: anchor matched %d times: %r" % (n, old[:60]))
    t = t.replace(old, new)

DECL = r"""
    localparam [31:0] BUFN = 32'h080000;                                // the 1152 x 896 buffer (2 064 384 bytes, ends below BUF1)
    reg mine = 0;                                                        // Alex's frame check is off while the 1152 phases run
    reg        my_arm = 0, my_ex_on = 0, my_done = 0;
    integer    my_skip = 0, my_nx_ow, my_nx_oh, my_nx_x0, my_nx_y0, my_nx_sm, my_tol = 0;
    integer    my_ow = 1152, my_oh = 896, my_x0 = 0, my_y0 = 0, my_sm = 0;
    integer    my_errs = 0, my_wrong = 0, my_late = 0, my_part = 0, my_pix = 0, my_shown = 0;
    integer    m_match, m_miss, m_wrong, mlx, mly, mc;
    reg [23:0] m_e, m_b;
    function [15:0] npix(input integer sx, input integer sy);
        reg [31:0] tt;
        begin tt = sx * 37 + sy * 11; npix = {sx[4:0], sy[5:0], sx[10:6]} ^ tt[15:0]; end
    endfunction
    function [23:0] w24(input [15:0] p);
        w24 = {p[15:11], p[15:13], p[10:5], p[10:9], p[4:0], p[4:2]};
    endfunction
    function [23:0] mexp(input integer x, input integer y);              // model: layer-relative output pixel (x, y)
        integer sx, sy, r, sx1, c, num;
        reg [23:0] a, b2, o;
        begin
            sx = (x * 1152) / my_ow; r = (x * 1152) % my_ow; sy = (y * 896) / my_oh;
            a = w24(npix(sx, sy)); o = a;
            if (my_sm) begin
                sx1 = (sx + 1 < 1152) ? sx + 1 : 1151; b2 = w24(npix(sx1, sy));
                for (c = 0; c < 3; c = c + 1) begin
                    num = a[8*c +: 8] * (my_ow - r) + b2[8*c +: 8] * r;
                    o[8*c +: 8] = (2 * num + my_ow) / (2 * my_ow);
                end
            end
            mexp = o;
        end
    endfunction
    function close(input [23:0] p, input [23:0] q, input integer tol);
        integer c, d;
        begin close = 1; for (c = 0; c < 3; c = c + 1) begin d = p[8*c +: 8] - q[8*c +: 8]; if (d > tol || d < -tol) close = 0; end end
    endfunction
    always @(negedge pix_clk) begin
        if (o_cx == 0 && o_cy == 0 && my_arm) begin
            mine = 1;
            if (my_skip > 0) begin my_skip = my_skip - 1; my_ex_on = 0; end
            else begin my_ex_on = 1; my_arm = 0; my_ow = my_nx_ow; my_oh = my_nx_oh; my_x0 = my_nx_x0; my_y0 = my_nx_y0; my_sm = my_nx_sm; end
        end
        if (o_cx == 768) begin m_match = 0; m_miss = 0; m_wrong = 0; end
        if (my_ex_on && o_de) begin
            mlx = o_cx - 768; mly = o_cy - 45; m_b = bg(o_cx, o_cy); my_pix = my_pix + 1;
            if (mlx >= my_x0 && mlx < my_x0 + my_ow && mly >= my_y0 && mly < my_y0 + my_oh) begin
                m_e = mexp(mlx - my_x0, mly - my_y0);
                if (close(o_rgb, m_e, my_tol)) m_match = m_match + 1;
                else if (o_rgb == m_b) m_miss = m_miss + 1;
                else begin
                    m_wrong = m_wrong + 1;
                    if (my_shown < 10) begin my_shown = my_shown + 1; $display("FAIL 1152 pixel (%0d, %0d): %06x, want %06x", mlx, mly, o_rgb, m_e); end
                end
            end else if (o_rgb != m_b) begin
                m_wrong = m_wrong + 1;
                if (my_shown < 10) begin my_shown = my_shown + 1; $display("FAIL 1152 pixel (%0d, %0d) outside the layer: %06x, want %06x", mlx, mly, o_rgb, m_b); end
            end
        end
        if (my_ex_on && o_cx == 2687 && o_cy >= 45) begin
            if (m_wrong) begin my_errs = my_errs + 1; my_wrong = my_wrong + m_wrong; end
            else if (m_miss && m_match) begin my_errs = my_errs + 1; my_part = my_part + 1; $display("FAIL 1152 line %0d shown in part", o_cy - 45); end
            else if (m_miss) my_late = my_late + 1;
        end
        if (my_ex_on && o_cx == 2687 && o_cy == 1124) begin my_ex_on = 0; my_done = 1; end
    end
    task mphase(input integer ow, input integer oh, input integer x0, input integer y0, input integer sm, input integer tol,
                input integer flip, input [8*10-1:0] nm);
        reg [31:0] s0, s1; integer e0, l0;
        begin
            while (!(o_cy == 600 && o_cx < 100)) @(negedge pix_clk);
            if (flip) wr32(17'h06088, BUFN);
            wr32(17'h06090, {16'd896, 16'd1152}); wr32(17'h06094, 32'd2304);
            wr32(17'h06098, {y0[15:0], x0[15:0]}); wr32(17'h060A8, {oh[15:0], ow[15:0]});
            wr32(17'h06080, 32'h03 | (sm ? 32'h40 : 32'h0));
            my_tol = tol; my_nx_ow = ow; my_nx_oh = oh; my_nx_x0 = x0; my_nx_y0 = y0; my_nx_sm = sm;
            my_skip = flip; my_done = 0; my_arm = 1; e0 = my_errs; l0 = my_late; my_pix = 0;
            rd32(17'h060A4, s0);
            while (!my_done) @(negedge pix_clk);
            rd32(17'h060A4, s1);
            $display("phase %0s: %0d x %0d at (%0d, %0d), smoothing %0d, tolerance %0d: %0d pixels checked, %0d line errors, %0d lines not shown, PX_STATUS underruns +%0d",
                     nm, ow, oh, x0, y0, sm, tol, my_pix, my_errs - e0, my_late - l0, (s1[15:8] - s0[15:8]) & 255);
            check(my_errs == e0, "1152 phase: every checked pixel as modelled");
        end
    endtask
"""
FILL = r"""
        if (!FMT2) begin
            // the 1152 x 896 source: R5 G6 B5 pattern of npix(), 8 pixels a DDR2 word
            for (y = 0; y < 896; y = y + 1)
                for (x = 0; x < 1152; x = x + 8)
                    mig.mem[(BUFN + y * 2304 + x * 2) >> 4] =
                        {npix(x + 7, y), npix(x + 6, y), npix(x + 5, y), npix(x + 4, y), npix(x + 3, y), npix(x + 2, y), npix(x + 1, y), npix(x, y)};
            mphase(1152, 896, 150, 50, 0, 0, 1, "P1152n");
            mphase(1388, 1080, 150, 0, 1, 1, 0, "P1388s");
            mine = 0;
        end
"""
r1("localparam [31:0] BUF0 = 32'h080000, BUF1 = 32'h280000, STILL = 32'h500000;\n",
   "localparam [31:0] BUF0 = 32'h080000, BUF1 = 32'h280000, STILL = 32'h500000;\n")
r1("    // ---- exact-output hashes", DECL + "\n    // ---- exact-output hashes")
r1("        if (o_de) begin\n            lx = o_cx - 768;", "        if (o_de && !mine) begin\n            lx = o_cx - 768;")
r1("        if (o_cx == 2687 && o_cy >= 45) begin\n            if (n_bad)", "        if (o_cx == 2687 && o_cy >= 45 && !mine) begin\n            if (n_bad)")
r1('        $display("frames %0d, late lines %0d, %0d line errors"', FILL + '        $display("frames %0d, late lines %0d, %0d line errors"')
open(out, "w", encoding="utf-8").write(t)
