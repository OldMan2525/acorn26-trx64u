// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/layer2_example.v). Owned by this core, yours to change; it is not part of the host contract.
//
// The Acorn Archimedes core, made from the example core of TRX64U-MC-CoreExample: the machine (MiSTer Archie's archimedes_top, rtl/src) with its memory in the DDR2
// (rtl/trx/acorn26_mem.v, port c_*), its own PLL clocks (rtl/trx/acorn26_clocks.v), and its picture (S3): the VIDC's stream, or the test picture while the
// machine is held, written by rtl/acorn26_fbw.v into a 640 x 512 RGB565 canvas in the DDR2 (D26, shown 2 x 2), which the host's pixel layer shows on HDMI and the host's A/V port
// scans out at 15 kHz (mono/host/hdmi_out.v, av_rgb.v). S4 (D28): the keyboard controller (rtl/acorn26_kart.v), the CMOS RAM
// (rtl/acorn26_cmos.v) and the sound (rtl/acorn26_audio.v). S5 (D30): the sector service of the floppies and the
// IDE podule's drives (rtl/acorn26_disk.v), which shares e_* with the frame writer (rtl/acorn26_eport.v).
// What is the host's contract here: the port list of this module (blocks/contract/layer2_ports.txt, `tools/layer2_ports.py check acorn26`),
// the register window cw_* at 0x101A0000, the e_* DDR2 port, the halt rule below, and the `[video]` rules of the frame buffer
// (docs/upstream/core-guide.md, "The frame buffer the host reads"). The register block (rtl/acorn26_regs.v), the writer, the test picture (rtl/acorn26_dots.v,
// rtl/acorn26_video.v), the clock loads and the idle values below are this core's.
// What this file fixes: the 640 x 512 canvas, which stands in four places that change together: acorn26_fbw's COLS and LINES, acorn26_regs' PIX_W and
// GEOM_LINES, app/desc.toml [video] w and h (and scale, x0 / y0), and FB_STRIDE's reset (1 MB a buffer). ID "ARCH", four buffers.
// tools/build_core.sh renames the module to `layer2`, the module the host top instantiates, and builds host and core flat as one bitstream
// (a large core). What the core does not use sits at the idle value of the host's decoupler: no drive, no IEC, no cartridge port.
// Network, USB and SD are the host's (the app uses them through the base); the way back to the host menu is the ICAP loader of the host top.
`timescale 1ns / 1ps
module layer2_acorn26 (
    input  wire IEC_ATN_I,
    input  wire IEC_CLOCK_I,
    input  wire IEC_DATA_I,
    input  wire SLOT_DMAn,
    input  wire SLOT_EXROMn,
    input  wire SLOT_GAMEn,
    input  wire SLOT_IRQn,
    input  wire SLOT_NMIn,
    input  wire SLOT_RST_I,
    input  wire adc_bclk,
    input  wire adc_lrck,
    input  wire adc_sdo,
    input  wire ap_gnt,
    input  wire app_cart_force_tgl,
    input  wire app_cart_kill_tgl,
    input  wire app_pause,
    input  wire app_stop,
    input  wire audio_sample_en,
    input  wire c2n_motor_i,
    input  wire c2n_read_i,
    input  wire c2n_sense_i,
    input  wire c2n_write_i,
    input  wire c64_freeze,
    input  wire c64_gclk,
    input  wire c64_halt_req,
    input  wire c64_restore,
    input  wire c_rd_valid,
    input  wire c_rdy,
    input  wire c_wdf_rdy,
    input  wire core_reset_req,
    input  wire cpu_clk,
    input  wire cpu_rst,
    input  wire cw_re,
    input  wire cw_we,
    input  wire dbg_re,
    input  wire dbg_trx_sel,
    input  wire dbg_we,
    input  wire ddr_calib,
    input  wire dma_bus,
    input  wire dma_req_tgl,
    input  wire dma_rom,
    input  wire dma_we,
    input  wire drv_c64_rst_n,
    input  wire drv_c64_stop,
    input  wire drv_done_tgl,
    input  wire drv_io_rd,
    input  wire drv_io_wr,
    input  wire drv_t16,
    input  wire drv_t1k,
    input  wire drv_t4,
    input  wire e_rd_valid,
    input  wire e_rdy,
    input  wire gcr_io_rd,
    input  wire gcr_io_wr,
    input  wire iec_port_off,
    input  wire iec_rst_n_cpu,
    input  wire mclk,
    input  wire mclk_rst,
    input  wire port_req,
    input  wire port_rom,
    input  wire port_we,
    input  wire pp_grant,
    input  wire pp_ready,
    input  wire px_ev_flip,
    input  wire px_ev_vsync,
    input  wire reu_cmd_ready,
    input  wire reu_rdata_valid,
    input  wire sid2x_clk,
    input  wire sidcv_we,
    input  wire smp_en,
    input  wire smp_f_done_tgl,
    input  wire snp_rack,
    input  wire snp_req,
    input  wire snp_rwn,
    input  wire stop_tgl,
    input  wire sys_clk,
    input  wire sys_rst,
    input  wire turbo_upd,
    input  wire ui_clk,
    input  wire ui_rst,
    input  wire [11:0] sidcv_addr,
    input  wire [127:0] c_rd_data,
    input  wire [127:0] drv_done_rdata,
    input  wire [15:0] dma_addr,
    input  wire [15:0] port_addr,
    input  wire [15:0] reu_rdata,
    input  wire [15:0] sid_base,
    input  wire [15:0] sid_mask,
    input  wire [16:0] cw_addr,
    input  wire [1:0] drv_halt_s,
    input  wire [1:0] mc_halt_s,
    input  wire [1:0] sid_res,
    input  wire [1:0] sid_waves,
    input  wire [1:0] vmode_sys,
    input  wire [23:0] dbg_addr,
    input  wire [23:0] drv_io_addr,
    input  wire [23:0] gcr_io_addr,
    input  wire [25:0] snp_addr,
    input  wire [2:0] sid_split,
    input  wire [31:0] dbg_wdata,
    input  wire [31:0] host_caps,
    input  wire [31:0] sid_gains,
    input  wire [31:0] sid_gains2,
    input  wire [31:0] smp_f_data,
    input  wire [31:0] snp_rdata,
    input  wire [31:0] snp_wdata,
    input  wire [31:0] usr_access,
    input  wire [3:0] paddle_cmp_i,
    input  wire [3:0] reu_s2,
    input  wire [3:0] sid_digi,
    input  wire [3:0] snp_be,
    input  wire [4:0] c64_joy1,
    input  wire [4:0] c64_joy2,
    input  wire [4:0] machine_ctl,
    input  wire [4:0] sid_lv_addr,
    input  wire [5:0] app_s2,
    input  wire [63:0] c64_keys,
    input  wire [63:0] ddr_cal,
    input  wire [7:0] SLOT_DATA,
    input  wire [7:0] bus_m_s2,
    input  wire [7:0] cart_type_s2,
    input  wire [7:0] cw_wdata,
    input  wire [7:0] dma_wdata,
    input  wire [7:0] drv_io_wdata,
    input  wire [7:0] gcr_io_wdata,
    input  wire [7:0] port_wdata,
    input  wire [7:0] px_rdata,
    input  wire [7:0] sidcv_wdata,
    input  wire [7:0] snp_dack_tag,
    input  wire [7:0] snp_rack_tag,
    input  wire [7:0] snp_tag,
    input  wire [7:0] turbo_en,
    input  wire [7:0] turbo_prefer,
    input  wire [9:0] cram_addr,
    output wire IEC_ATN_O,
    output wire IEC_CLOCK_O,
    output wire IEC_DATA_O,
    output wire SLOT_ADDRDIR,
    output wire SLOT_ADDROEn,
    output wire SLOT_BA,
    output wire SLOT_DATADIR,
    output wire SLOT_DATAOEn,
    output wire SLOT_DOTCLK,
    output wire SLOT_IO1n,
    output wire SLOT_IO2n,
    output wire SLOT_PHI2,
    output wire SLOT_ROMHn,
    output wire SLOT_ROMLn,
    output wire ap_req,
    output wire c2n_motor_en,
    output wire c2n_motor_o,
    output wire c2n_read_en,
    output wire c2n_read_o,
    output wire c2n_sense_o,
    output wire c2n_write_en,
    output wire c2n_write_o,
    output wire c64_atn_o,
    output wire c64_ce,
    output wire c64_clk_o,
    output wire c64_data_o,
    output wire c64_halted,
    output wire c_en,
    output wire c_wdf_wren,
    output wire cart_active,
    output wire cw_ack,
    output wire cw_irq,
    output wire d7ff_ev,
    output wire dbg_ev,
    output wire dbg_own,
    output wire dbg_stop,
    output wire dma_done_tgl,
    output wire drv_clk_o,
    output wire drv_data_o,
    output wire drv_io_ack,
    output wire drv_io_nc,
    output wire drv_tgl,
    output wire drv_we,
    output wire e_en,
    output wire e_wdf_wren,
    output wire gate_frz,
    output wire gcr_io_ack,
    output wire gcr_io_nc,
    output wire paddle_adj_en,
    output wire paddle_adj_o,
    output wire paddle_dis_en,
    output wire paddle_dis_o,
    output wire pp_eof,
    output wire pp_req,
    output wire pp_valid,
    output wire px_re,
    output wire px_we,
    output wire reu_cmd_valid,
    output wire reu_cmd_we,
    output wire sid_sock1_n,
    output wire sid_sock2_n,
    output wire sid_sock_addr,
    output wire slot_ahi_t,
    output wire slot_d_t,
    output wire slot_rst_o,
    output wire slot_rw,
    output wire smp_f_tgl,
    output wire trx_j_rvalid,
    output wire win_cram_use,
    output wire win_port_rom,
    output wire win_port_use,
    output wire win_port_we,
    output wire [127:0] c_wdf_data,
    output wire [127:0] e_wdf_data,
    output wire [15:0] ap_addr,
    output wire [15:0] c_wdf_mask,
    output wire [15:0] e_wdf_mask,
    output wire [15:0] reu_wdata,
    output wire [15:0] slot_a,
    output wire [15:0] tx_view,
    output wire [15:0] win_port_addr,
    output wire [1:0] reu_wdata_we,
    output wire [23:0] reu_cmd_addr,
    output wire [255:0] drive_dbg,
    output wire [25:0] drv_addr,
    output wire [26:0] c_addr,
    output wire [26:0] e_addr,
    output wire [26:0] smp_f_addr,
    output wire [2:0] c_cmd,
    output wire [2:0] drive_leds_n,
    output wire [2:0] e_cmd,
    output wire [31:0] drv_wdata,
    output wire [31:0] trx_j_rdata,
    output wire [3:0] cram_rdata,
    output wire [3:0] drv_be,
    output wire [3:0] pix_color,
    output wire [4:0] c64_leds,
    output wire [7:0] ap_wdata,
    output wire [7:0] cw_rdata,
    output wire [7:0] d7ff_data,
    output wire [7:0] dma_rdata_q,
    output wire [7:0] drv_io_rdata,
    output wire [7:0] gcr_io_rdata,
    output wire [7:0] pp_data,
    output wire [7:0] ram_rdata,
    output wire [7:0] sid_lv_data,
    output wire [7:0] slot_d_o,
    output wire [7:0] win_port_wdata,
    output wire [8:0] pix_y,
    output wire [9:0] pix_x,
    output wire [9:0] win_cram_addr,
    output wire signed [23:0] audio_l,
    output wire signed [23:0] audio_r,
    // T259 P6, the large core's flat build only (layer2_extra, mono/core.toml): the standard of the A/V port's scan-out; 1 = 60 Hz (the machine's picture is 60 Hz, D8)
    output wire av_v60
);

    // ---------------------------------------------------------------- the machine: raster, pattern, frame count
    // CTRL (0x0A0): b0 reset hold, b1 halt (Freeze), b3:2 the pattern (the menu's "Test picture", app/desc.toml)
    // The halt line is the host's rule: c64_halt_req carries the app's stop (blocks/host/top.v: c64_halt_req = machine_ctl[3] | (app_stop & app_pause)),
    // so never OR app_pause (a permission, 1 on the board the whole time) or app_stop into it: the machine would be held from power-on.
    wire [7:0]  ctrl;
    wire [7:0]  run;
    wire        halt = c64_halt_req | mc_halt_s[1] | machine_ctl[1] | ctrl[1];
    reg         halted_q = 1'b0;
    always @(posedge cpu_clk) halted_q <= halt;
    wire [7:0]  vmode;
    assign c64_halted = halted_q;
    assign c64_leds = 5'd0;

    // ---------------------------------------------------------------- the Archimedes: clocks, memory, machine
    wire clk_sys, clk_pix, pll_locked, rst_sys, rst_pix;
    acorn26_clocks a26clk (
        .cpu_clk(cpu_clk), .rst_in(cpu_rst | ctrl[0] | ~run[0] | ~ddr_calib),   // RUN b0 = 0 (power-up): no ROM yet, the machine waits in reset
        .clk_sys(clk_sys), .clk_pix(clk_pix), .locked(pll_locked), .rst_sys(rst_sys), .rst_pix(rst_pix)
    );
    // the memory's FIFOs get a reset of the clock alone (not the machine's): they must not be cleared by the app's reset hold while a DDR2 read is in flight
    (* ASYNC_REG = "TRUE" *) reg [1:0] mrst_q = 2'b11;
    always @(posedge clk_sys) mrst_q <= {mrst_q[0], ~pll_locked};
    (* ASYNC_REG = "TRUE" *) reg [1:0] mhold_q = 2'b00;
    always @(posedge clk_sys) mhold_q <= {mhold_q[0], halt};

    wire        mem_cyc, mem_stb, mem_we, mem_ack, mem_quiet;
    wire [3:0]  mem_sel;
    wire [23:2] mem_adr;
    wire [1:0]  mem_dma;
    wire [31:0] mem_wdat, mem_rdat;
    wire [31:0] st_rd, st_miss, st_vrestart;
    acorn26_mem mem (
        .clk(clk_sys), .rst(mrst_q[1]), .flush(rst_sys), .hold(mhold_q[1]), .cpu_wait(4'd0),
        .stb(mem_stb), .cyc(mem_cyc), .we(mem_we), .sel(mem_sel), .adr(mem_adr), .wdat(mem_wdat), .dma(mem_dma),
        .ack(mem_ack), .rdat(mem_rdat),
        .st_rd(st_rd), .st_miss(st_miss), .st_wr(), .st_vrestart(st_vrestart), .st_vwait(), .quiet(mem_quiet),
        .ui_clk(ui_clk), .ui_rst(ui_rst | ~ddr_calib),
        .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy),
        .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid)
    );

    wire [1:0] vid_baseclk, vid_selpix;
    wire       vid_hires, cepix, cevid, ceaud, m_vsync, v_en;
    wire [3:0] v_r, v_g, v_b;
    acorn26_vce vce (
        .clk_pix(clk_pix), .rst_pix(rst_pix), .baseclk(vid_baseclk), .selpix(vid_selpix), .hires_mono(vid_hires),
        .cepix(cepix), .cevid(cevid)
    );
    acorn26_ace ace (.clk_sys(clk_sys), .baseclk(vid_baseclk), .ceaud(ceaud));

    // ---------------------------------------------------------------- S4 (D28): keyboard + mouse, CMOS RAM + clock, sound
    wire [7:0] kb_out, kb_in, kbd_stat, rk_wdata, m_dx, m_dy, cm_addr, cm_wdata, cm_rdata, cm_cnt;
    wire       kb_out_stb, kb_in_stb, rk_we, rk_room, m_tgl, cm_tgl, i2c_do, i2c_di, i2c_ck;
    wire [2:0] m_btn;
    wire [15:0] snd_l, snd_r;
    acorn26_kart u_kart (
        .clk(clk_sys), .rst(rst_sys), .hold(mhold_q[1]), .arm_data(kb_out), .arm_stb(kb_out_stb), .kbd_data(kb_in), .kbd_stb(kb_in_stb),
        .keys(c64_keys), .cpu_clk(cpu_clk), .rk_we(rk_we), .rk_wdata(rk_wdata), .rk_room(rk_room),
        .m_dx(m_dx), .m_dy(m_dy), .m_tgl(m_tgl), .m_btn(m_btn), .stat(kbd_stat)
    );
    acorn26_cmos u_cmos (
        .clk(clk_sys), .rst(rst_sys), .scl(i2c_ck), .sda_o(i2c_do), .sda_i(i2c_di),
        .a_addr(cm_addr), .a_wdata(cm_wdata), .a_tgl(cm_tgl), .a_rdata(cm_rdata), .cnt(cm_cnt)
    );
    acorn26_audio u_snd (
        .clk(clk_sys), .in_l(snd_l), .in_r(snd_r), .mute(rst_sys | mhold_q[1]), .mclk(mclk), .out_l(audio_l), .out_r(audio_r)
    );

    // ---------------------------------------------------------------- S5 (D30): floppies, hard disks, the podule's ROM
    wire [1:0]  fi_mnt, fd_rd, fd_wr, fd_present, fd_tgl, hd_present, hd_tgl;
    wire [31:0] fi_size, fd_lba, hd_size0, hd_size1, hd_lba, mb_lba;
    wire        fd_ack, hd_rd, hd_wr, hd_unit, hd_ack, sb_we, mb_tgl, mb_we, mb_unit, mb_done_tgl, pr_tgl, dirty_we, dl_empty, dl_pop, dl_full;
    wire [15:0] fd_din, hd_din, sb_dout;
    wire [7:0]  sb_addr, pr_d, dirty, dl_head;
    wire [3:0]  mb_tag, mb_done_tag;
    wire [13:0] pr_a;
    wire        dp_valid, dp_we, dp_ready;
    wire [26:0] dp_addr;
    wire [127:0] dp_data, dp_rdata;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pr_s = 3'd0;
    always @(posedge clk_sys) pr_s <= {pr_s[1:0], pr_tgl};
    wire        prom_we = pr_s[2] ^ pr_s[1];
    acorn26_disk disk (
        .clk(clk_sys), .rst(mrst_q[1]),
        .f_rd(fd_rd), .f_wr(fd_wr), .f_lba(fd_lba), .f_ack(fd_ack), .f_din(fd_din), .f_mounted(fi_mnt), .f_size(fi_size),
        .h_rd(hd_rd), .h_wr(hd_wr), .h_unit(hd_unit), .h_lba(hd_lba), .h_ack(hd_ack), .h_din(hd_din),
        .b_addr(sb_addr), .b_dout(sb_dout), .b_we(sb_we),
        .fd_present(fd_present), .fd_tgl(fd_tgl), .dirty_we(dirty_we), .dirty(dirty),
        .mb_tgl(mb_tgl), .mb_we(mb_we), .mb_unit(mb_unit), .mb_lba(mb_lba), .mb_tag(mb_tag), .mb_done_tgl(mb_done_tgl), .mb_done_tag(mb_done_tag),
        .ui_clk(ui_clk), .ui_rst(ui_rst | ~ddr_calib), .p_valid(dp_valid), .p_we(dp_we), .p_addr(dp_addr), .p_data(dp_data), .p_ready(dp_ready), .p_rdata(dp_rdata)
    );
    // the dirty log: a sector right after one in the same 8 KB is not logged again unless the log was read empty meanwhile; an entry lost flips dl_ovf
    reg  [7:0]  dl_last = 8'd0;
    reg         dl_same = 1'b0, dl_ovf = 1'b0;
    wire [4:0]  dl_used;
    wire        dl_wr = dirty_we & ~(dl_same & dl_last == dirty & dl_used > 5'd1);
    always @(posedge clk_sys) begin
        if (dirty_we) begin dl_last <= dirty; dl_same <= 1'b1; end
        if (dl_wr & dl_full) dl_ovf <= ~dl_ovf;
    end
    acorn26_afifo #(.W(8), .AW(4)) dlog (.wclk(clk_sys), .wrst(mrst_q[1]), .wr(dl_wr), .wdata(dirty), .full(dl_full), .wused(dl_used),
        .rclk(cpu_clk), .rrst(1'b0), .rd(dl_pop), .rdata(dl_head), .empty(dl_empty));

    // D33: the trace of the floppy controller

    // CLKCPU = 42000000 is archimedes_top's default (acorn26 patch): no parameter here, so the full build can link the machine's out-of-context
    // checkpoint into a black box of this name (build.tcl, machine_ooc.tcl)
    archimedes_top machine (
        .CLKCPU_I(clk_sys), .CLKPIX_I(clk_pix), .CEPIX_I(cepix), .CEVID_I(cevid), .SELPIX_O(vid_selpix), .HIRES_MONO_O(vid_hires),
        .CLKAUD_I(clk_sys), .CEAUD_I(ceaud),
        .RESET_I(rst_sys), .RESET_VIDEO_I(rst_pix), .RESET_VIDEO_CPU_I(rst_sys), .RESET_COMMAND_I(rst_pix),
        .MEM_CYC_O(mem_cyc), .MEM_STB_O(mem_stb), .MEM_WE_O(mem_we), .MEM_ACK_I(mem_ack), .MEM_ERR_I(1'b0), .MEM_RTY_I(1'b0),
        .MEM_SEL_O(mem_sel), .MEM_CTI_O(), .MEM_ADDR_O(mem_adr), .MEM_DMA_O(mem_dma), .MEM_DAT_I(mem_rdat), .MEM_DAT_O(mem_wdat),
        .HSYNC(), .VSYNC(m_vsync), .VIDEO_R(v_r), .VIDEO_G(v_g), .VIDEO_B(v_b), .VIDEO_EN(v_en),
        .VIDBASECLK_O(vid_baseclk), .VIDSYNCPOL_O(),
        .I2C_DOUT(i2c_do), .I2C_DIN(i2c_di), .I2C_CLOCK(i2c_ck), .fdd_led(), .hdd_led(),
        .img_mounted(fi_mnt), .img_wp(1'b0), .img_size(fi_size), .sd_lba(fd_lba), .sd_rd(fd_rd), .sd_wr(fd_wr), .sd_ack(fd_ack),
        .sd_buff_addr(sb_addr), .sd_buff_dout(sb_dout), .sd_buff_din(fd_din), .sd_buff_wr(sb_we),
        .POD_ROM_WE(prom_we), .POD_ROM_A(pr_a), .POD_ROM_D(pr_d),
        .HD_PRESENT(hd_present), .HD_TGL(hd_tgl), .HD_SIZE0(hd_size0), .HD_SIZE1(hd_size1),
        .HD_RD(hd_rd), .HD_WR(hd_wr), .HD_UNIT(hd_unit), .HD_LBA(hd_lba), .HD_ACK(hd_ack), .HD_DIN(hd_din),
        .KBD_OUT_DATA(kb_out), .KBD_OUT_STROBE(kb_out_stb), .KBD_IN_DATA(kb_in), .KBD_IN_STROBE(kb_in_stb),
        .JOYSTICK0(5'd0), .JOYSTICK1(5'd0), .AUDIO_L(snd_l), .AUDIO_R(snd_r)
    );

    // frames of the machine's own video: VSYNC rising edges in clk_pix. Debug words DBG (0x0B0-0x0BF) for the bring-up (S6), read from their
    // own clocks: the regs block takes a value only when two samples in a row agree (a busy counter may read stale; never a fault):
    // 0B0 VIDC vsyncs, 0B4 CPU line reads, 0B8 of them DDR2 misses, 0BC video stream restarts. INFO = the frames the writer completed (the layer2
    // bench checks it).
    reg        vs_q = 1'b0;
    reg [31:0] vs_cnt = 32'd0;
    always @(posedge clk_pix) begin
        vs_q <= m_vsync;
        if (m_vsync & ~vs_q) vs_cnt <= vs_cnt + 32'd1;
    end

    wire [31:0] fb_base, fb_stride;
    wire [7:0]  fb_latest, fb_seq;
    wire [15:0] fb_over;
    // ---------------------------------------------------------------- the picture (S3): the VIDC, or the test picture while the machine is held
    // Both in clk_pix. The machine runs = rst_pix low (RUN b0 set, CTRL b0 clear, the DDR2 calibrated): then the VIDC's stream (VIDEO_EN = border + display,
    // as MiSTer shows it; mode 23 one mono dot per cepix); otherwise the S0 test picture (CTRL b3:2, "Test picture") at clk_pix / 4 (a 97 Hz raster: the
    // writer takes the frames it can). The writer (rtl/acorn26_fbw.v) puts either in the middle of the 640 x 512 canvas the host's layer shows.
    (* ASYNC_REG = "TRUE" *) reg [1:0] prst_q = 2'b11, phalt_q = 2'b00;
    reg [1:0]  tp_div = 2'd0;
    always @(posedge clk_pix) begin
        prst_q <= {prst_q[0], ~pll_locked};
        phalt_q <= {phalt_q[0], halted_q};
        tp_div <= tp_div + 2'd1;
    end
    wire [15:0] tp_rgb;
    wire        tp_hb, tp_vb, tp_dot;
    acorn26_video tpic (
        .cpu_clk(cpu_clk), .hold(ctrl[0]), .halt(halted_q), .pattern(ctrl[3:2]), .mclk(clk_pix), .ce(tp_div == 2'd0), .mclk_rst(prst_q[1]),
        .rgb565(tp_rgb), .hblank(tp_hb), .vblank(tp_vb), .dotst(tp_dot), .video_rst(), .frames()
    );
    wire        src_v = ~rst_pix;
    wire [31:0] fb_frames, vid_geom;
    wire [15:0] vid_skip;
    wire        fw_en, fw_rdy;
    wire [26:0] fw_addr;
    wire [127:0] fw_data;
    wire [15:0] fw_mask;
    acorn26_fbw #(.COLS(640), .LINES(512)) fbw (
        .clk(clk_pix), .rst(prst_q[1]), .hold(phalt_q[1]),
        .ce(src_v ? cepix : tp_dot), .en(src_v ? v_en : ~tp_hb & ~tp_vb), .vs(src_v ? ~m_vsync : tp_vb),
        .mono(src_v & vid_hires), .mono_dot(v_r[3]),
        .rgb565(src_v ? {v_r, v_r[3], v_g, v_g[3:2], v_b, v_b[3]} : tp_rgb),
        .geo(vid_geom), .overruns(fb_over), .skipped(vid_skip),
        .fb_base(fb_base), .fb_stride(fb_stride),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .e_addr(fw_addr), .e_cmd(), .e_en(fw_en), .e_rdy(fw_rdy),
        .e_wdf_data(fw_data), .e_wdf_mask(fw_mask), .e_wdf_wren(),
        .latest(fb_latest), .seq(fb_seq), .frames(fb_frames)
    );

    // S5: the e_* port, the frame writer first
    acorn26_eport eport (
        .ui_clk(ui_clk), .ui_rst(ui_rst),
        .a_valid(fw_en), .a_addr(fw_addr), .a_data(fw_data), .a_mask(fw_mask), .a_ready(fw_rdy),
        .b_valid(dp_valid), .b_we(dp_we), .b_addr(dp_addr), .b_data(dp_data), .b_ready(dp_ready), .b_rdata(dp_rdata),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren),
        .e_rd_valid(e_rd_valid), .rd_data(c_rd_data)     // one read data bus for all ports
    );

    // STATUS b2 the memory is quiet, b3 the machine is out of reset (both clk_sys signals, 2 flops into cpu_clk)
    (* ASYNC_REG = "TRUE" *) reg [1:0] mq_q = 2'b00, mr_q = 2'b00;
    always @(posedge cpu_clk) begin
        mq_q <= {mq_q[0], mem_quiet};
        mr_q <= {mr_q[0], ~rst_sys};
    end
    wire [7:0] status = {4'd0, mr_q[1], mq_q[1], halted_q, ctrl[0] | cpu_rst};

    // ---------------------------------------------------------------- the window the app reads (0x101A0000, app/gateware.toml)
    acorn26_regs #(.ID(32'h48435241), .GEOM_LINES(16'd512), .PIX_W(16'd640)) regs (     // ID "ARCH", byte 0 first
        .clk(cpu_clk), .we(cw_we), .re(cw_re), .addr(cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(cw_ack), .irq(cw_irq),
        .build(usr_access), .ddr_cal(ddr_cal), .px_we(px_we), .px_re(px_re), .px_rdata(px_rdata),
        .ev_vsync(px_ev_vsync), .ev_flip(px_ev_flip), .ctrl(ctrl), .run(run), .vmode(vmode), .vid_geom(vid_geom), .vid_skip(vid_skip),
        .rk_we(rk_we), .rk_wdata(rk_wdata), .rk_room(rk_room), .m_dx(m_dx), .m_dy(m_dy), .m_tgl(m_tgl), .m_btn(m_btn),
        .cm_addr(cm_addr), .cm_wdata(cm_wdata), .cm_tgl(cm_tgl), .cm_rdata(cm_rdata), .cm_cnt(cm_cnt), .kbd_stat(kbd_stat),
        .fd_present(fd_present), .fd_tgl(fd_tgl), .hd_present(hd_present), .hd_tgl(hd_tgl), .hd_size0(hd_size0), .hd_size1(hd_size1),
        .mb_tgl(mb_tgl), .mb_we(mb_we), .mb_unit(mb_unit), .mb_lba(mb_lba), .mb_tag(mb_tag), .mb_done_tgl(mb_done_tgl), .mb_done_tag(mb_done_tag),
        .pr_a(pr_a), .pr_d(pr_d), .pr_tgl(pr_tgl), .dl_empty(dl_empty), .dl_head(dl_head), .dl_ovf(dl_ovf), .dl_pop(dl_pop),
        .status(status), .info(fb_frames), .dbg({st_vrestart, st_miss, st_rd, vs_cnt}),
        .fb_latest(fb_latest), .fb_seq(fb_seq), .fb_over(fb_over), .fb_base(fb_base), .fb_stride(fb_stride)
    );

    // the drive and GCR windows: nothing behind them, they answer at once with 0 (a stray access is no bus timeout)
    reg drv_ack_r = 1'b0, gcr_ack_r = 1'b0;
    always @(posedge cpu_clk) begin
        drv_ack_r <= drv_io_rd | drv_io_wr;
        gcr_ack_r <= gcr_io_rd | gcr_io_wr;
    end
    assign drv_io_ack = drv_ack_r;
    assign gcr_io_ack = gcr_ack_r;
    assign drv_io_rdata = 8'd0;
    assign gcr_io_rdata = 8'd0;
    assign drv_io_nc = 1'b0;
    assign gcr_io_nc = 1'b0;

    // ---------------------------------------------------------------- the raster the host's scaler locks to
    // Colour 0, not tied to the picture, never stops. Its line count sets the outputs' rate (av_rgb.v: 60 Hz below 288 lines, MultiCore T259 D38).
    // As the SNES and the Vectrex (vectrex-trx64u-dev 44ea318): the System Mode stays PAL (sys_clk 31.5278 MHz, the HDMI synthesizer's reference: the app
    // never writes C64_VIDEOFORMAT); "Video system" only asks the host for the 50 / 60 Hz HDMI row (picture_set_system) and sets VMODE b0 here.
    // 60 Hz: 501 x 263 dots of 4 sys_clk = 2004 x 263 sys_clk = 59.82 Hz (av_rgb.v's HT4 2004 for s60 at vmode 0); 50 Hz: 504 x 312 = 50.12 Hz (HT4 2016).
    // vmode_sys (the host's System Mode) is not used any more.
    (* ASYNC_REG = "TRUE" *) reg [1:0] r60_s = 2'b11;
    wire       r60 = r60_s[1];
    reg [1:0] dph = 2'd0;
    reg [9:0] dx = 10'd0;
    reg [8:0] dy = 9'd0;
    always @(posedge sys_clk) begin
        r60_s <= {r60_s[0], vmode[0]};
        dph <= dph + 2'd1;
        if (dph == 2'd3) begin
            if (dx >= (r60 ? 10'd500 : 10'd503)) begin
                dx <= 10'd0;
                dy <= (dy >= (r60 ? 9'd262 : 9'd311)) ? 9'd0 : dy + 9'd1;
            end else dx <= dx + 10'd1;
        end
    end
    assign pix_color = 4'd0;
    assign pix_x = dx;
    assign pix_y = dy;

    // ---------------------------------------------------------------- a load on every clock port (MultiCore's DDT cores do the same)
    acorn26_clk_load ld_gclk (.clk(c64_gclk));
    wire _unused_vm = &{1'b0, vmode_sys, mclk_rst};
    acorn26_clk_load ld_sid2 (.clk(sid2x_clk));
    acorn26_clk_load ld_adc  (.clk(adc_bclk));

    assign c64_ce = 1'b1;               // the enable of the host's c64_gclk gate: 0 would stop that clock
    assign gate_frz = 1'b1;             // the app's C64_STOP may pause the core (top.v: app_pause = gate_frz & !machine_ctl[4])

    // ---------------------------------------------------------------- idle values (the host decoupler's, MultiCore host/top.v)
    assign IEC_ATN_O = 1'b0;
    assign IEC_CLOCK_O = 1'b0;
    assign IEC_DATA_O = 1'b0;
    assign c64_atn_o = 1'b1;
    assign c64_clk_o = 1'b1;
    assign c64_data_o = 1'b1;
    assign drv_clk_o = 1'b1;
    assign drv_data_o = 1'b1;
    assign SLOT_ADDRDIR = 1'b1;
    assign SLOT_ADDROEn = 1'b1;
    assign SLOT_BA = 1'b1;
    assign SLOT_DATADIR = 1'b1;
    assign SLOT_DATAOEn = 1'b1;
    assign SLOT_DOTCLK = 1'b0;
    assign SLOT_IO1n = 1'b1;
    assign SLOT_IO2n = 1'b1;
    assign SLOT_PHI2 = 1'b0;
    assign SLOT_ROMHn = 1'b1;
    assign SLOT_ROMLn = 1'b1;
    assign slot_a = {16{1'b1}};
    assign slot_ahi_t = 1'b1;
    assign slot_d_o = {8{1'b1}};
    assign slot_d_t = 1'b1;
    assign slot_rst_o = 1'b0;
    assign slot_rw = 1'b1;
    assign ap_addr = 16'd0;
    assign ap_req = 1'b0;
    assign ap_wdata = 8'd0;
    assign cart_active = 1'b0;
    assign cram_rdata = 4'd0;
    assign d7ff_data = 8'd0;
    assign d7ff_ev = 1'b0;
    assign dbg_ev = 1'b0;
    assign dbg_own = 1'b0;
    assign dbg_stop = 1'b0;
    assign dma_done_tgl = 1'b0;
    assign dma_rdata_q = 8'd0;
    assign drive_dbg = 256'd0;
    assign drive_leds_n = 3'b111;
    assign drv_addr = 26'd0;
    assign drv_be = 4'd0;
    assign drv_tgl = 1'b0;
    assign drv_we = 1'b0;
    assign drv_wdata = 32'd0;
    assign paddle_adj_en = 1'b0;
    assign paddle_adj_o = 1'b0;
    assign paddle_dis_en = 1'b0;
    assign paddle_dis_o = 1'b0;
    assign av_v60 = vmode[0];   // the A/V scan-out's standard follows "Video system" (VMODE b0, quasi static; the same bit as the idle raster)
    assign pp_data = 8'd0;
    assign pp_eof = 1'b0;
    assign pp_req = 1'b0;
    assign pp_valid = 1'b0;
    assign ram_rdata = 8'd0;
    assign reu_cmd_addr = 24'd0;
    assign reu_cmd_valid = 1'b0;
    assign reu_cmd_we = 1'b0;
    assign reu_wdata = 16'd0;
    assign reu_wdata_we = 2'd0;
    assign sid_lv_data = 8'd0;
    assign sid_sock1_n = 1'b1;
    assign sid_sock2_n = 1'b1;
    assign sid_sock_addr = 1'b0;
    assign smp_f_addr = 27'd0;
    assign smp_f_tgl = 1'b0;
    assign c2n_motor_en = 1'b0;
    assign c2n_motor_o = 1'b0;
    assign c2n_read_en = 1'b0;
    assign c2n_read_o = 1'b0;
    assign c2n_sense_o = 1'b0;
    assign c2n_write_en = 1'b0;
    assign c2n_write_o = 1'b0;
    assign trx_j_rdata = 32'd0;
    assign trx_j_rvalid = 1'b1;         // the JTAG read of the TRX window completes at once (the decoupler's value)
    assign tx_view = 16'd0;
    assign win_cram_addr = 10'd0;
    assign win_cram_use = 1'b0;
    assign win_port_addr = 16'd0;
    assign win_port_rom = 1'b0;
    assign win_port_use = 1'b0;
    assign win_port_wdata = 8'd0;
    assign win_port_we = 1'b0;

endmodule
