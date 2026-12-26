// SPDX-License-Identifier: GPL-3.0-or-later
// S4 (D28): the VIDC's stereo sound (16 bit signed at clk_sys) as 24 bit samples of the host's audio clock: the average of 875 clocks (48 kHz), handed to
// mclk by a toggle (the scheme of cores/pet/rtl/trx/pet_audio.v). Full scale of the VIDC's 8 channels, +-31,616, becomes +-8.1 M. mute: silence.
`timescale 1ns / 1ps
module acorn26_audio (
    input  wire               clk,
    input  wire signed [15:0] in_l,
    input  wire signed [15:0] in_r,
    input  wire               mute,
    input  wire               mclk,
    output reg  signed [23:0] out_l = 24'sd0,
    output reg  signed [23:0] out_r = 24'sd0
);
    reg  [9:0] cnt = 10'd0;
    reg  signed [25:0] al = 26'sd0, ar = 26'sd0, sl = 26'sd0, sr = 26'sd0;      // 875 x 32768 = 28.7 M
    reg  signed [23:0] ql = 24'sd0, qr = 24'sd0;
    reg        tgl = 1'b0, calc = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] t = 3'd0;
    // x 75 / 256 = 64 + 8 + 2 + 1
    function signed [23:0] scale(input signed [25:0] a);
        reg signed [32:0] p;
        begin p = (a <<< 6) + (a <<< 3) + (a <<< 1) + a; p = p >>> 8;
              scale = (p > 33'sd8388607) ? 24'sh7FFFFF : (p < -33'sd8388608) ? 24'sh800000 : p[23:0]; end
    endfunction
    always @(posedge clk) begin
        calc <= 1'b0;
        if (cnt == 10'd874) begin
            cnt <= 10'd0; calc <= 1'b1;
            sl <= mute ? 26'sd0 : al + in_l; sr <= mute ? 26'sd0 : ar + in_r;
            al <= 26'sd0; ar <= 26'sd0;
        end else begin
            cnt <= cnt + 10'd1; al <= al + in_l; ar <= ar + in_r;
        end
        if (calc) begin ql <= scale(sl); qr <= scale(sr); tgl <= ~tgl; end
    end
    always @(posedge mclk) begin
        t <= {t[1:0], tgl};
        if (t[2] ^ t[1]) begin out_l <= ql; out_r <= qr; end
    end
endmodule
