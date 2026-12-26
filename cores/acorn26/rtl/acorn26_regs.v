// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/rtl/example_regs.v). Owned by this core, yours to change; it is not part of the host contract.
//
// The register block of the example: the bytes at 0x101A0000 in the app's window cw_*, the part of the host's TRX IO block (blocks/common/trx_io.v)
// that the generic core application uses. The offsets are the ones of app/gateware.toml (TOML A); change both together.
// What this file fixes: the ID parameter, the geometry parameters GEOM_LINES and PIX_W (the picture's size, 16 bit each; layer2 passes the same
// numbers as acorn26_fbw's COLS and LINES), four frame buffers (FB_LATEST holds a 2 bit buffer number), no register of the machine besides
// CTRL, STATUS and INFO, and the reset values of FB_BASE and FB_STRIDE below.
//   000-003 ID        the core's ID (parameter ID: four ASCII characters, byte 0 first)
//   004 CAPS 0xC0     b6 page 6 (pixel layer), b7 RGB565 pixel layer: the host's, forwarded below
//   005 CAPS2 0x02    b1 BUILD is there
//   006 CONTRACT      the layer-2 contract this core was written for (2)
//   008-00B BUILD     the bitstream's build stamp (USR_ACCESS)
//   010 IRQ_EN, 014 IRQ_CAUSE (W1C)   b7 page flip done (px_ev_flip), b6 video frame start (px_ev_vsync)
//   020-027 DDR_CAL   the host's DDR2 calibration
//   035-036 GEOM_LINES  lines of the frame buffer (16 bit)    037-038 PIX_W pixels per line of it (16 bit)
//   0A0 CTRL     RW   b0 reset hold, b1 halt (Freeze)
//   0A4 STATUS   R    b0 in reset, b1 held (Freeze); the core's own bits above (acorn26: b2 memory quiet, b3 machine out of reset)
//   0A8-0AB INFO R    the core's own 32 bit word (the example: the frame counter)
//   0AC RUN      RW   acorn26: b0 lets the Archimedes run (0 after power-up: reset until the app has loaded the ROM; not in CTRL,
//                     which the app rewrites from its settings)
//   0AD VMODE    RW   acorn26: b0 the idle raster is the 60 Hz one (501 x 263, else 504 x 312) and the A/V port's standard (av_v60);
//                     the app's "Video system" (as the Vectrex's VXMODE b6). Reset 0x01 (NTSC 60 Hz, D8)
//   0B0-0BF DBG  R    acorn26: four debug words from any clock (layer2_acorn26.v says which)
//   0C0 FB_LATEST R   b7 valid, b1:0 the buffer of the newest complete frame
//   0C1 FRAME_SEQ R   8 bit counter that changes with every complete frame
//   0C2-0C3 FB_OVERRUNS R   lines that could not be handed to the DDR2 side in time
//   0C4-0C7 FB_BASE   RW  DDR2 byte address of frame buffer 0 (default 0x01800000: the REU block of the host; the four buffers end at 0x01C00000)
//   0C8-0CB FB_STRIDE RW  bytes between the four frame buffers (default 0x00100000: a 640 x 512 RGB565 canvas is 655,360 bytes)
//   0D0-0D3 VID_GEOM  R   acorn26: the frame writer's geometry (acorn26_fbw.v geo: b10:0 W, b25:16 H, b27 vdec, b28 hdec, b29 dblh, b30 dblv, b31 mono)
//   0D4-0D5 VID_SKIP  R   acorn26: frames the writer did not capture (16 bit, wrapping)
//   0E0 RAWKEY    RW  S4: a write queues one USB key event {release, Archimedes row[2:0], column[3:0]} (7F = a GUI key); read b0: 8 more fit
//   0E1 MOUSE_DX, 0E2 MOUSE_DY (sends the pair), 0E3 MOUSE_BTN   W   S4: the USB mouse (HID signs; b0 left, b1 right, b2 middle)
//   0E4 CMOS_ADDR RW, 0E5 CMOS_DATA RW   S4: a byte of the PCF8583 (rtl/acorn26_cmos.v); the app waits 1 us after each write
//   0E6 CMOS_CNT  R   S4: changes when the machine changed a CMOS byte
//   0E7 KBD_STAT  R   S4: the keyboard controller (b2:0 state, 3 = idle after the handshake; b3 key scan on, b4 mouse on, b7:5 LEDs)
//   00C FEATURES  R   S5: b0 the hard disks' size registers count sectors
//   100 / 110 FLOPPY_MOUNT  RW  S5: b0 the image of drive 0 / 1 lies in the DDR2; every write announces it
//   180 / 188 HDF_MOUNT  RW  S5: b0 the hard disk 0 / 1 is there; every write announces it. 184-187 / 18C-18F HDF_SIZE  W: its 512 byte sectors
//   1A0 MBOX_STATUS R  S5: b0 a sector is asked for, b1 write, b2 the hard disk, b7:4 tag. 1A4-1A7 MBOX_LBA R. 1A8 MBOX_DONE W: b7:4 the tag answered
//   1B0, 1B1 PODROM_ADDR W, 1B2 PODROM_DATA W  S5: a byte of the IDE podule's ROM; the address counts on (the app waits 1 us after each byte)
//   1F0 DLOG_STATUS R b0 not empty, b1 overflow (write b1 clears). 1F1 DLOG_TRACK R (8 KB unit), 1F2 DLOG_DRIVE R, 1F3 DLOG_POP W  S5: written floppy sectors
//   page 6 (0x6000-0x6FFF)   forwarded to the host's pixel layer (px_we, px_re, px_rdata)
//   everything else reads 0 and is acknowledged.
`timescale 1ns / 1ps
module acorn26_regs #(
    parameter [31:0] ID = 32'h48435241,         // "ARCH", byte 0 first
    parameter [15:0] GEOM_LINES = 16'd256,
    parameter [15:0] PIX_W = 16'd352
) (
    input  wire        clk,                         // cpu_clk
    input  wire        we,
    input  wire        re,
    input  wire [16:0] addr,
    input  wire [7:0]  wdata,
    output wire [7:0]  rdata,
    output wire        ack,
    output wire        irq,
    input  wire [31:0] build,
    input  wire [63:0] ddr_cal,
    output wire        px_we,
    output wire        px_re,
    input  wire [7:0]  px_rdata,
    input  wire        ev_vsync,
    input  wire        ev_flip,
    output wire [7:0]  ctrl,
    input  wire [7:0]  status,
    input  wire [31:0] info,
    input  wire [127:0] dbg,
    output wire [7:0]  run,
    output wire [7:0]  vmode,
    input  wire [31:0] vid_geom,
    input  wire [15:0] vid_skip,
    output wire        rk_we,                       // one cpu_clk with rk_wdata
    output wire [7:0]  rk_wdata,
    input  wire        rk_room,
    output wire [7:0]  m_dx,
    output wire [7:0]  m_dy,
    output wire        m_tgl,
    output wire [2:0]  m_btn,
    output wire [7:0]  cm_addr,
    output wire [7:0]  cm_wdata,
    output wire        cm_tgl,
    input  wire [7:0]  cm_rdata,
    input  wire [7:0]  cm_cnt,
    input  wire [7:0]  kbd_stat,
    output wire [1:0]  fd_present,                  // S5: quasi static; the toggles say "look again"
    output wire [1:0]  fd_tgl,
    output wire [1:0]  hd_present,
    output wire [1:0]  hd_tgl,
    output wire [31:0] hd_size0,
    output wire [31:0] hd_size1,
    input  wire        mb_tgl,                      // S5: a request; its words stand before the toggle
    input  wire        mb_we,
    input  wire        mb_unit,
    input  wire [31:0] mb_lba,
    input  wire [3:0]  mb_tag,
    output wire        mb_done_tgl,
    output wire [3:0]  mb_done_tag,
    output wire [13:0] pr_a,
    output wire [7:0]  pr_d,
    output wire        pr_tgl,
    input  wire        dl_empty,                    // S5: the dirty log's head, in clk
    input  wire [7:0]  dl_head,
    input  wire        dl_ovf,                      // any clock: a toggle per entry lost
    output reg         dl_pop = 1'b0,
    input  wire [7:0]  fb_latest,                   // from the frame writer's clock: a value counts when two samples in a row agree
    input  wire [7:0]  fb_seq,
    input  wire [15:0] fb_over,
    output wire [31:0] fb_base,
    output wire [31:0] fb_stride
);
    // the offsets of app/gateware.toml (TOML A), copied here by hand: a register moved there moves here
    localparam [11:0] R_IDENT_ID = 12'h000;
    localparam [11:0] R_IDENT_CAPS = 12'h004;
    localparam [11:0] R_IDENT_CAPS2 = 12'h005;
    localparam [11:0] R_IDENT_CONTRACT = 12'h006;
    localparam [11:0] R_IDENT_BUILD = 12'h008;
    localparam [11:0] R_IRQ_IRQ_EN = 12'h010;
    localparam [11:0] R_IRQ_IRQ_CAUSE = 12'h014;
    localparam [11:0] R_DDR_CAL_DDR_CAL0 = 12'h020;
    localparam [11:0] R_DDR_CAL_DDR_CAL1 = 12'h024;
    localparam [11:0] R_GEOM_LINES = 12'h035;
    localparam [11:0] R_GEOM_PIX_W = 12'h037;
    localparam [11:0] R_MACHINE_CTRL = 12'h0A0;
    localparam [11:0] R_MACHINE_STATUS = 12'h0A4;
    localparam [11:0] R_MACHINE_FRAMES = 12'h0A8;
    localparam [11:0] R_ARC_RUN = 12'h0AC;
    localparam [11:0] R_ARC_VMODE = 12'h0AD;
    localparam [11:0] R_VID_GEOM = 12'h0D0;
    localparam [11:0] R_VID_SKIP = 12'h0D4;
    localparam [11:0] R_INPUT_RAWKEY = 12'h0E0;
    localparam [11:0] R_INPUT_MOUSE_DX = 12'h0E1;
    localparam [11:0] R_INPUT_MOUSE_DY = 12'h0E2;
    localparam [11:0] R_INPUT_MOUSE_BTN = 12'h0E3;
    localparam [11:0] R_CMOS_ADDR = 12'h0E4;
    localparam [11:0] R_CMOS_DATA = 12'h0E5;
    localparam [11:0] R_CMOS_CNT = 12'h0E6;
    localparam [11:0] R_CMOS_KBD_STAT = 12'h0E7;
    localparam [11:0] R_FEAT_FEATURES = 12'h00C;
    localparam [11:0] R_FLOPPY_MOUNT0 = 12'h100;
    localparam [11:0] R_FLOPPY_MOUNT1 = 12'h110;
    localparam [11:0] R_HDF_MOUNT0 = 12'h180;
    localparam [11:0] R_HDF_SIZE0 = 12'h184;
    localparam [11:0] R_HDF_MOUNT1 = 12'h188;
    localparam [11:0] R_HDF_SIZE1 = 12'h18C;
    localparam [11:0] R_MBOX_STATUS = 12'h1A0;
    localparam [11:0] R_MBOX_LBA = 12'h1A4;
    localparam [11:0] R_MBOX_DONE = 12'h1A8;
    localparam [11:0] R_PODROM_ADDR = 12'h1B0;
    localparam [11:0] R_PODROM_DATA = 12'h1B2;
    localparam [11:0] R_DLOG_STATUS = 12'h1F0;
    localparam [11:0] R_DLOG_TRACK = 12'h1F1;
    localparam [11:0] R_DLOG_DRIVE = 12'h1F2;
    localparam [11:0] R_DLOG_POP = 12'h1F3;
    localparam [11:0] R_VIDEO_FB_LATEST = 12'h0C0;
    localparam [11:0] R_VIDEO_FRAME_SEQ = 12'h0C1;
    localparam [11:0] R_VIDEO_FB_OVERRUNS = 12'h0C2;
    localparam [11:0] R_VIDEO_FB_BASE = 12'h0C4;
    localparam [11:0] R_VIDEO_FB_STRIDE = 12'h0C8;
    reg [7:0]  ctrl_r = 8'h00;
    reg [7:0]  run_r = 8'h00;
    reg [7:0]  vmode_r = 8'h01;
    reg [31:0] fbb_r = 32'h01800000, fbs_r = 32'h00100000;
    reg [7:0]  l_a = 8'd0, l_b = 8'd0, l_q = 8'd0, n_a = 8'd0, n_b = 8'd0, n_q = 8'd0;
    reg [15:0] o_a = 16'd0, o_b = 16'd0, o_q = 16'd0;
    reg [31:0] i_a = 32'd0, i_b = 32'd0, i_q = 32'd0;
    reg [127:0] d_a = 128'd0, d_b = 128'd0, d_q = 128'd0;
    reg [7:0]  s_a = 8'd0, s_b = 8'd0, s_q = 8'd0;
    reg [31:0] g_a = 32'd0, g_b = 32'd0, g_q = 32'd0;
    reg [15:0] k_a = 16'd0, k_b = 16'd0, k_q = 16'd0;
    reg [7:0]  mdx_r = 8'd0, mdy_r = 8'd0, cma_r = 8'd0, cmd_r = 8'd0;
    reg [2:0]  mbt_r = 3'd0;
    reg        mtg_r = 1'b0, cmt_r = 1'b0;
    reg [23:0] c_a = 24'd0, c_b = 24'd0, c_q = 24'd0;
    reg [1:0]  fdp_r = 2'd0, fdt_r = 2'd0, hdp_r = 2'd0, hdt_r = 2'd0;
    reg [31:0] hs0_r = 32'd0, hs1_r = 32'd0, mbl_r = 32'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] mbt_s = 3'd0, dlo_s = 3'd0;
    reg        mbw_r = 1'b0, mbu_r = 1'b0, mbd_r = 1'b0, prt_r = 1'b0, dlo_r = 1'b0;
    reg [3:0]  mtag_r = 4'd0, mdt_r = 4'd0;
    reg [13:0] pra_r = 14'd0, prw_r = 14'd0;
    reg [7:0]  prd_r = 8'd0;
    wire       mb_pend = mtag_r != mdt_r;
    reg [7:0]  irq_en = 8'd0, cause = 8'd0;
    reg [7:0]  q = 8'd0;
    reg        q_p6 = 1'b0, ack_r = 1'b0;
    wire       win  = addr[16];
    wire [3:0] page = addr[15:12];
    wire [11:0] off = addr[11:0];
    wire [7:0] ev = {ev_flip, ev_vsync, 6'b000000};

    assign px_we = we & ~win & (page == 4'h6);
    assign px_re = re & ~win & (page == 4'h6);
    assign rk_we = we & ~win & (page == 4'h0) & (off == R_INPUT_RAWKEY);
    assign rk_wdata = wdata;
    assign m_dx = mdx_r;
    assign m_dy = mdy_r;
    assign m_tgl = mtg_r;
    assign m_btn = mbt_r;
    assign cm_addr = cma_r;
    assign cm_wdata = cmd_r;
    assign cm_tgl = cmt_r;
    assign fd_present = fdp_r;
    assign fd_tgl = fdt_r;
    assign hd_present = hdp_r;
    assign hd_tgl = hdt_r;
    assign hd_size0 = hs0_r;
    assign hd_size1 = hs1_r;
    assign mb_done_tgl = mbd_r;
    assign mb_done_tag = mdt_r;
    assign pr_a = prw_r;
    assign pr_d = prd_r;
    assign pr_tgl = prt_r;
    assign ctrl = ctrl_r;
    assign run = run_r;
    assign vmode = vmode_r;
    assign fb_base = fbb_r;
    assign fb_stride = fbs_r;
    assign ack = ack_r;
    assign irq = |(irq_en & cause);
    assign rdata = q_p6 ? px_rdata : q;

    always @(posedge clk) begin
        l_a <= fb_latest; l_b <= l_a; if (l_a == l_b) l_q <= l_b;
        n_a <= fb_seq;    n_b <= n_a; if (n_a == n_b) n_q <= n_b;
        o_a <= fb_over;   o_b <= o_a; if (o_a == o_b) o_q <= o_b;
        i_a <= info;      i_b <= i_a; if (i_a == i_b) i_q <= i_b;
        d_a <= dbg;       d_b <= d_a; if (d_a == d_b) d_q <= d_b;
        s_a <= status;    s_b <= s_a; if (s_a == s_b) s_q <= s_b;
        g_a <= vid_geom;  g_b <= g_a; if (g_a == g_b) g_q <= g_b;
        c_a <= {kbd_stat, cm_cnt, cm_rdata}; c_b <= c_a; if (c_a == c_b) c_q <= c_b;
        k_a <= vid_skip;  k_b <= k_a; if (k_a == k_b) k_q <= k_b;
        mbt_s <= {mbt_s[1:0], mb_tgl};
        if (mbt_s[2] ^ mbt_s[1]) begin mbw_r <= mb_we; mbu_r <= mb_unit; mbl_r <= mb_lba; mtag_r <= mb_tag; end
        dlo_s <= {dlo_s[1:0], dl_ovf};
        if (dlo_s[2] ^ dlo_s[1]) dlo_r <= 1'b1;
        dl_pop <= 1'b0;
        cause <= cause | ev;
        ack_r <= 1'b0;
        if (re | we) ack_r <= 1'b1;
        q_p6 <= 1'b0;
        if (re && !win && page == 4'h6) q_p6 <= 1'b1;

        if (we && !win && page == 4'h0) begin
            case (off)
                R_IRQ_IRQ_EN: irq_en <= wdata;
                R_IRQ_IRQ_CAUSE: cause <= (cause & ~wdata) | ev;
                R_MACHINE_CTRL: ctrl_r <= wdata;
                R_ARC_RUN: run_r <= wdata;
                R_ARC_VMODE: vmode_r <= wdata;
                R_INPUT_MOUSE_DX: mdx_r <= wdata;
                R_INPUT_MOUSE_DY: begin mdy_r <= wdata; mtg_r <= ~mtg_r; end
                R_INPUT_MOUSE_BTN: mbt_r <= wdata[2:0];
                R_CMOS_ADDR: cma_r <= wdata;
                R_CMOS_DATA: begin cmd_r <= wdata; cmt_r <= ~cmt_r; end
                R_FLOPPY_MOUNT0: begin fdp_r[0] <= wdata[0]; fdt_r[0] <= ~fdt_r[0]; end
                R_FLOPPY_MOUNT1: begin fdp_r[1] <= wdata[0]; fdt_r[1] <= ~fdt_r[1]; end
                R_HDF_MOUNT0: begin hdp_r[0] <= wdata[0]; hdt_r[0] <= ~hdt_r[0]; end
                R_HDF_MOUNT1: begin hdp_r[1] <= wdata[0]; hdt_r[1] <= ~hdt_r[1]; end
                R_HDF_SIZE0: hs0_r[7:0] <= wdata;
                R_HDF_SIZE0 + 12'd1: hs0_r[15:8] <= wdata;
                R_HDF_SIZE0 + 12'd2: hs0_r[23:16] <= wdata;
                R_HDF_SIZE0 + 12'd3: hs0_r[31:24] <= wdata;
                R_HDF_SIZE1: hs1_r[7:0] <= wdata;
                R_HDF_SIZE1 + 12'd1: hs1_r[15:8] <= wdata;
                R_HDF_SIZE1 + 12'd2: hs1_r[23:16] <= wdata;
                R_HDF_SIZE1 + 12'd3: hs1_r[31:24] <= wdata;
                R_MBOX_DONE: if (mb_pend && wdata[7:4] == mtag_r) begin mdt_r <= wdata[7:4]; mbd_r <= ~mbd_r; end
                R_PODROM_ADDR: pra_r[7:0] <= wdata;
                R_PODROM_ADDR + 12'd1: pra_r[13:8] <= wdata[5:0];
                R_PODROM_DATA: begin prw_r <= pra_r; prd_r <= wdata; prt_r <= ~prt_r; pra_r <= pra_r + 14'd1; end
                R_DLOG_STATUS: if (wdata[1]) dlo_r <= 1'b0;
                R_DLOG_POP: dl_pop <= 1'b1;
                R_VIDEO_FB_BASE: fbb_r[7:0] <= wdata;
                R_VIDEO_FB_BASE + 12'd1: fbb_r[15:8] <= wdata;
                R_VIDEO_FB_BASE + 12'd2: fbb_r[23:16] <= wdata;
                R_VIDEO_FB_BASE + 12'd3: fbb_r[31:24] <= wdata;
                R_VIDEO_FB_STRIDE: fbs_r[7:0] <= wdata;
                R_VIDEO_FB_STRIDE + 12'd1: fbs_r[15:8] <= wdata;
                R_VIDEO_FB_STRIDE + 12'd2: fbs_r[23:16] <= wdata;
                R_VIDEO_FB_STRIDE + 12'd3: fbs_r[31:24] <= wdata;
                default: ;
            endcase
        end

        q <= 8'h00;
        if (!win && page == 4'h0) begin
            case (off)
                R_IDENT_ID: q <= ID[7:0];
                R_IDENT_ID + 12'd1: q <= ID[15:8];
                R_IDENT_ID + 12'd2: q <= ID[23:16];
                R_IDENT_ID + 12'd3: q <= ID[31:24];
                R_IDENT_CAPS: q <= 8'hC0;
                R_IDENT_CAPS2: q <= 8'h02;
                R_IDENT_CONTRACT: q <= 8'd2;
                R_IDENT_BUILD: q <= build[7:0];
                R_IDENT_BUILD + 12'd1: q <= build[15:8];
                R_IDENT_BUILD + 12'd2: q <= build[23:16];
                R_IDENT_BUILD + 12'd3: q <= build[31:24];
                R_IRQ_IRQ_EN: q <= irq_en;
                R_IRQ_IRQ_CAUSE: q <= cause;
                R_DDR_CAL_DDR_CAL0: q <= ddr_cal[7:0];
                R_DDR_CAL_DDR_CAL0 + 12'd1: q <= ddr_cal[15:8];
                R_DDR_CAL_DDR_CAL0 + 12'd2: q <= ddr_cal[23:16];
                R_DDR_CAL_DDR_CAL0 + 12'd3: q <= ddr_cal[31:24];
                R_DDR_CAL_DDR_CAL1: q <= ddr_cal[39:32];
                R_DDR_CAL_DDR_CAL1 + 12'd1: q <= ddr_cal[47:40];
                R_DDR_CAL_DDR_CAL1 + 12'd2: q <= ddr_cal[55:48];
                R_DDR_CAL_DDR_CAL1 + 12'd3: q <= ddr_cal[63:56];
                R_GEOM_LINES: q <= GEOM_LINES[7:0];
                R_GEOM_LINES + 12'd1: q <= GEOM_LINES[15:8];
                R_GEOM_PIX_W: q <= PIX_W[7:0];
                R_GEOM_PIX_W + 12'd1: q <= PIX_W[15:8];
                R_MACHINE_CTRL: q <= ctrl_r;
                R_ARC_RUN: q <= run_r;
                R_ARC_VMODE: q <= vmode_r;
                R_INPUT_RAWKEY: q <= {7'd0, rk_room};
                R_CMOS_ADDR: q <= cma_r;
                R_CMOS_DATA: q <= c_q[7:0];
                R_CMOS_CNT: q <= c_q[15:8];
                R_CMOS_KBD_STAT: q <= c_q[23:16];
                R_FEAT_FEATURES: q <= 8'h01;
                R_FLOPPY_MOUNT0: q <= {7'd0, fdp_r[0]};
                R_FLOPPY_MOUNT1: q <= {7'd0, fdp_r[1]};
                R_HDF_MOUNT0: q <= {7'd0, hdp_r[0]};
                R_HDF_MOUNT1: q <= {7'd0, hdp_r[1]};
                R_MBOX_STATUS: q <= {mtag_r, 1'b0, mbu_r, mbw_r, mb_pend};
                R_MBOX_LBA: q <= mbl_r[7:0];
                R_MBOX_LBA + 12'd1: q <= mbl_r[15:8];
                R_MBOX_LBA + 12'd2: q <= mbl_r[23:16];
                R_MBOX_LBA + 12'd3: q <= mbl_r[31:24];
                R_DLOG_STATUS: q <= {6'd0, dlo_r, ~dl_empty};
                R_DLOG_TRACK: q <= {1'b0, dl_head[6:0]};
                R_DLOG_DRIVE: q <= {7'd0, dl_head[7]};
                R_VID_GEOM: q <= g_q[7:0];
                R_VID_GEOM + 12'd1: q <= g_q[15:8];
                R_VID_GEOM + 12'd2: q <= g_q[23:16];
                R_VID_GEOM + 12'd3: q <= g_q[31:24];
                R_VID_SKIP: q <= k_q[7:0];
                R_VID_SKIP + 12'd1: q <= k_q[15:8];
                R_MACHINE_STATUS: q <= s_q;
                R_MACHINE_FRAMES: q <= i_q[7:0];
                R_MACHINE_FRAMES + 12'd1: q <= i_q[15:8];
                R_MACHINE_FRAMES + 12'd2: q <= i_q[23:16];
                R_MACHINE_FRAMES + 12'd3: q <= i_q[31:24];
                R_VIDEO_FB_LATEST: q <= l_q;
                R_VIDEO_FRAME_SEQ: q <= n_q;
                R_VIDEO_FB_OVERRUNS: q <= o_q[7:0];
                R_VIDEO_FB_OVERRUNS + 12'd1: q <= o_q[15:8];
                R_VIDEO_FB_BASE: q <= fbb_r[7:0];
                R_VIDEO_FB_BASE + 12'd1: q <= fbb_r[15:8];
                R_VIDEO_FB_BASE + 12'd2: q <= fbb_r[23:16];
                R_VIDEO_FB_BASE + 12'd3: q <= fbb_r[31:24];
                R_VIDEO_FB_STRIDE: q <= fbs_r[7:0];
                R_VIDEO_FB_STRIDE + 12'd1: q <= fbs_r[15:8];
                R_VIDEO_FB_STRIDE + 12'd2: q <= fbs_r[23:16];
                R_VIDEO_FB_STRIDE + 12'd3: q <= fbs_r[31:24];
                default: if (off[11:4] == 8'h0B) q <= d_q[8*off[3:0] +: 8];
            endcase
        end
    end
endmodule
