// SPDX-License-Identifier: GPL-3.0-or-later
// S5 (D30): the sector service: 512 byte sectors between the drives of the machine and the DDR2, one at a time. The scheme (images in a DDR2 window, a dirty log,
// a mailbox with a staging sector and a tag, the request open until its DONE) is MultiCore's cores/amiga/rtl/trx/amiga_sdc.v, which the base's media engines
// (window_media, sector_media of app/desc.toml) know; written new for two clients with 16 bit buffers.
//   floppies (fdc1772 sd_*): the whole image lies in the window: DDR2 FD_W + drive * FD_STRIDE_W; a written sector logs {drive, lba / 16} (8 KB units)
//   hard disks (acorn26_ata s_*): the application copies the sector between the file and the staging sector STAGE_W for each mailbox request
// A started sector always runs to its end, also over a reset of the machine (the clients ignore one they did not ask for), so nothing stale stays in the queues.
`timescale 1ns / 1ps
module acorn26_disk #(
    parameter [26:0] FD_W = 27'h0E00000,            // byte 0x01C00000 / 2
    parameter [26:0] FD_STRIDE_W = 27'h0080000,     // 1 MB
    parameter [26:0] STAGE_W = 27'h0F00000          // byte 0x01E00000 / 2
) (
    input  wire         clk,                        // clk_sys
    input  wire         rst,                        // the clock's own reset, not the machine's
    // the floppy controller
    input  wire [1:0]   f_rd,
    input  wire [1:0]   f_wr,
    input  wire [31:0]  f_lba,
    output reg          f_ack = 1'b0,
    input  wire [15:0]  f_din,
    output reg  [1:0]   f_mounted = 2'd0,
    output reg  [31:0]  f_size = 32'd0,
    // the hard disks
    input  wire         h_rd,
    input  wire         h_wr,
    input  wire         h_unit,
    input  wire [31:0]  h_lba,
    output reg          h_ack = 1'b0,
    input  wire [15:0]  h_din,
    // both
    output reg  [7:0]   b_addr = 8'd0,
    output reg  [15:0]  b_dout = 16'd0,
    output reg          b_we = 1'b0,
    // the application (quasi static, toggles)
    input  wire [1:0]   fd_present,
    input  wire [1:0]   fd_tgl,
    output reg          dirty_we = 1'b0,
    output reg  [7:0]   dirty = 8'd0,               // {drive, lba / 16}
    output reg          mb_tgl = 1'b0,
    output reg          mb_we = 1'b0,
    output reg          mb_unit = 1'b0,
    output reg  [31:0]  mb_lba = 32'd0,
    output reg  [3:0]   mb_tag = 4'd0,
    input  wire         mb_done_tgl,
    input  wire [3:0]   mb_done_tag,
    // ui_clk: client B of acorn26_eport
    input  wire         ui_clk,
    input  wire         ui_rst,
    output wire         p_valid,
    output wire         p_we,
    output wire [26:0]  p_addr,
    output wire [127:0] p_data,
    input  wire         p_ready,
    input  wire [127:0] p_rdata
);
    localparam [31:0] ADF = 32'd819200;
    // ---- clk <-> ui_clk: one 16 byte burst at a time each way in flight per queue entry
    reg          cq_wr = 1'b0, rq_rd = 1'b0, cq_rd = 1'b0, rq_wr = 1'b0;
    reg  [155:0] cq_d = 156'd0;
    reg  [127:0] rq_d = 128'd0;
    wire [155:0] cq_q;
    wire [127:0] rq_q;
    wire         cq_full, cq_empty, rq_empty;
    acorn26_afifo #(.W(156), .AW(2)) cq (.wclk(clk), .wrst(rst), .wr(cq_wr), .wdata(cq_d), .full(cq_full), .wused(),
        .rclk(ui_clk), .rrst(ui_rst), .rd(cq_rd), .rdata(cq_q), .empty(cq_empty));
    acorn26_afifo #(.W(128), .AW(2)) rq (.wclk(ui_clk), .wrst(ui_rst), .wr(rq_wr), .wdata(rq_d), .full(), .wused(),
        .rclk(clk), .rrst(rst), .rd(rq_rd), .rdata(rq_q), .empty(rq_empty));
    reg          u_on = 1'b0, u_idle = 1'b1;
    reg  [155:0] u_c = 156'd0;
    assign p_valid = u_on;
    assign {p_we, p_addr, p_data} = u_c;
    always @(posedge ui_clk) begin
        cq_rd <= 1'b0; rq_wr <= 1'b0;
        if (ui_rst) begin u_on <= 1'b0; u_idle <= 1'b1; end
        else if (!u_on) begin
            u_idle <= cq_empty & ~cq_rd;
            if (!cq_empty && !cq_rd) begin u_c <= cq_q; cq_rd <= 1'b1; u_on <= 1'b1; u_idle <= 1'b0; end
        end else if (p_ready) begin
            u_on <= 1'b0;
            if (!p_we) begin rq_d <= p_rdata; rq_wr <= 1'b1; end
        end
    end
    (* ASYNC_REG = "TRUE" *) reg [1:0] idle_s = 2'b00;
    always @(posedge clk) idle_s <= {idle_s[0], u_idle};

    // ---- the application's answers
    (* ASYNC_REG = "TRUE" *) reg [2:0] md = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ft0 = 2'd0, ft1 = 2'd0, ft2 = 2'd0;
    reg  [3:0] ans = 4'd0;
    reg  [1:0] mpend = 2'd0;
    reg  [2:0] mwait = 3'd0;
    wire       open = ans != mb_tag;

    localparam [3:0] S_IDLE = 4'd0, S_POST = 4'd1, S_MBOX = 4'd2, S_RD = 4'd3, S_STRM = 4'd4, S_WADR = 4'd5, S_WGET = 4'd6, S_WPUT = 4'd7, S_WEND = 4'd8, S_FIN = 4'd9;
    reg  [3:0]   s = S_IDLE;
    reg          hd = 1'b0, wr = 1'b0, drv = 1'b0;
    reg  [31:0]  lba = 32'd0;
    reg  [5:0]   issued = 6'd0, got = 6'd0;
    reg  [2:0]   w = 3'd0;
    reg  [5:0]   dly = 6'd0;
    reg  [127:0] acc = 128'd0;
    wire [26:0]  base = hd ? STAGE_W : FD_W + (drv ? FD_STRIDE_W : 27'd0) + {8'd0, lba[10:0], 8'd0};

    always @(posedge clk) begin
        cq_wr <= 1'b0; rq_rd <= 1'b0; b_we <= 1'b0; dirty_we <= 1'b0;
        md <= {md[1:0], mb_done_tgl};
        if (md[2] ^ md[1]) ans <= mb_done_tag;

        // ---- a floppy announced: the size stands, then the edge of f_mounted (one drive after the other); not while a floppy sector moves
        ft0 <= fd_tgl; ft1 <= ft0; ft2 <= ft1;
        mpend <= mpend | (ft2 ^ ft1);
        if (mwait != 3'd0) begin
            mwait <= mwait - 3'd1;
            if (mwait == 3'd1) f_mounted <= 2'd0;
        end else if (mpend != 2'd0 && !f_ack) begin
            f_size <= fd_present[~mpend[0]] ? ADF : 32'd0;
            f_mounted <= mpend[0] ? 2'b01 : 2'b10;
            mpend <= (mpend & (mpend - 2'd1)) | (ft2 ^ ft1); mwait <= 3'd7;
        end

        case (s)
            S_IDLE: begin
                issued <= 6'd0; got <= 6'd0; w <= 3'd0; b_addr <= 8'd0; dly <= 6'd0;
                if (|f_rd || |f_wr) begin
                    hd <= 1'b0; wr <= ~|f_rd; drv <= |f_rd ? ~f_rd[0] : ~f_wr[0]; lba <= f_lba; f_ack <= 1'b1;
                    s <= |f_rd ? S_RD : S_WADR;
                end else if ((h_rd || h_wr) && !open) begin
                    hd <= 1'b1; wr <= h_wr; drv <= h_unit; lba <= h_lba; h_ack <= 1'b1;
                    s <= h_wr ? S_WADR : S_POST;
                end
            end
            S_POST: begin mb_we <= wr; mb_unit <= drv; mb_lba <= lba; mb_tag <= mb_tag + 4'd1; dly <= dly + 6'd1; s <= S_MBOX; end
            S_MBOX: begin
                if (dly == 6'd1) begin mb_tgl <= ~mb_tgl; dly <= 6'd2; end       // the words of the request stand before its toggle
                else if (!open) s <= wr ? S_FIN : S_RD;
            end
            S_RD, S_STRM: begin
                if (issued != 6'd32 && (issued - got) < 6'd3 && !cq_full && !cq_wr) begin
                    cq_wr <= 1'b1; cq_d <= {1'b0, base + {18'd0, issued, 3'd0}, 128'd0}; issued <= issued + 6'd1;
                end
                if (s == S_RD) begin
                    if (!rq_empty && !rq_rd) begin acc <= rq_q; rq_rd <= 1'b1; w <= 3'd0; s <= S_STRM; end
                end else begin
                    b_we <= 1'b1; b_addr <= {got[4:0], w}; b_dout <= acc[15:0]; acc <= {16'd0, acc[127:16]}; w <= w + 3'd1;
                    if (w == 3'd7) begin got <= got + 6'd1; s <= (got == 6'd31) ? S_FIN : S_RD; end
                end
            end
            S_WADR: begin dly <= dly + 6'd1; if (dly == 6'd3) begin dly <= 6'd0; s <= S_WGET; end end   // b_addr -> the client's buffer -> din
            S_WGET: begin
                acc <= {hd ? h_din : f_din, acc[127:16]}; b_addr <= b_addr + 8'd1; w <= w + 3'd1;
                s <= (w == 3'd7) ? S_WPUT : S_WADR;
            end
            S_WPUT: if (!cq_full && !cq_wr) begin
                cq_wr <= 1'b1; cq_d <= {1'b1, base + {18'd0, issued, 3'd0}, acc}; issued <= issued + 6'd1; dly <= 6'd0;
                s <= (issued == 6'd31) ? S_WEND : S_WADR;
            end
            S_WEND: if (dly != 6'd40) dly <= dly + 6'd1;                         // the queue is seen, then empty: the DDR2 has the sector
                else if (idle_s[1]) begin
                    dly <= 6'd0;
                    if (hd) s <= S_POST; else begin dirty_we <= 1'b1; dirty <= {drv, lba[10:4]}; s <= S_FIN; end
                end
            default: begin f_ack <= 1'b0; h_ack <= 1'b0; if (dly == 6'd63) s <= S_IDLE; dly <= dly + 6'd1; end     // S_FIN: the client sees the end
        endcase
        if (rst) begin s <= S_IDLE; f_ack <= 1'b0; h_ack <= 1'b0; end
    end
endmodule
