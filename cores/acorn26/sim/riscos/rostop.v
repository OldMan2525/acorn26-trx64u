// SPDX-License-Identifier: GPL-3.0-or-later
// The machine, keyboard controller, CMOS RAM and memory controller with one clock, for tb_riscos.cpp: real RISC OS in simulation (D35).
module rostop(input clk, input rst, input [63:0] keys, input c_rdy, output [26:0] c_addr, output [2:0] c_cmd, output c_en, output [127:0] c_wdf_data, output [15:0] c_wdf_mask, input [127:0] c_rd_data, input c_rd_valid,
 input [1:0] img_mounted, input [31:0] img_size, output [31:0] sd_lba, output [1:0] sd_rd, output [1:0] sd_wr, input sd_ack, input [7:0] sd_buff_addr, input [15:0] sd_buff_dout, output [15:0] sd_buff_din, input sd_buff_wr,
 input prom_we, input [13:0] prom_a, input [7:0] prom_d, input [1:0] hd_present, input [1:0] hd_tgl, input [31:0] hd_size, output hd_rd, output hd_wr, output [31:0] hd_lba, input hd_ack, output [15:0] hd_din,
 output fdt_we, output [31:0] fdt_d, output vs, output [23:2] madr, output mack, output mwe, output [1:0] mdma,
 // what the CPU reads and writes, for the checker of tb_riscos.cpp
 output ck_v, output ck_we, output ck_c, output ck_flush, output [31:0] ck_a, output [31:0] ck_w, output [31:0] ck_r, output [3:0] ck_be,
 output fw_en, output [26:0] fw_a, output [127:0] fw_d, output [31:0] geo, output [31:0] vframes,          // the frame writer's words, for shot:
 input [7:0] m_dx, input [7:0] m_dy, input m_tgl, input [2:0] m_btn);
 wire [3:0] vr, vg, vb; wire ven;
 wire [1:0] selpix, baseclk; wire hm, ce1, cev1, ceaud; wire mcyc,mstb; wire [3:0] msel; wire [31:0] mdi, mdo; wire [7:0] ko, ki; wire kos, kis, ido, idi, ick;
 // pixel clock = clk (42 MHz): twice the enables of the 97 MHz clock would be needed; the frame rate is about half, no matter
 acorn26_vce vce(.clk_pix(clk), .rst_pix(rst), .baseclk(baseclk), .selpix(selpix), .hires_mono(hm), .cepix(ce1), .cevid(cev1));
 acorn26_ace ace(.clk_sys(clk), .baseclk(baseclk), .ceaud(ceaud));
 archimedes_top #(.CLKCPU(42000000)) dut(.CLKCPU_I(clk), .CLKPIX_I(clk), .CEPIX_I(ce1), .CEVID_I(cev1), .SELPIX_O(selpix), .HIRES_MONO_O(hm), .CLKAUD_I(clk), .CEAUD_I(ceaud),
  .RESET_I(rst), .RESET_VIDEO_I(rst), .RESET_VIDEO_CPU_I(rst), .RESET_COMMAND_I(rst), .MEM_CYC_O(mcyc), .MEM_STB_O(mstb), .MEM_WE_O(mwe), .MEM_ACK_I(mack), .MEM_ERR_I(1'b0), .MEM_RTY_I(1'b0), .MEM_SEL_O(msel), .MEM_CTI_O(), .MEM_ADDR_O(madr), .MEM_DMA_O(mdma), .MEM_DAT_I(mdi), .MEM_DAT_O(mdo),
  .HSYNC(), .VSYNC(vs), .VIDEO_R(vr), .VIDEO_G(vg), .VIDEO_B(vb), .VIDEO_EN(ven), .VIDBASECLK_O(baseclk), .VIDSYNCPOL_O(), .I2C_DOUT(ido), .I2C_DIN(idi), .I2C_CLOCK(ick), .fdd_led(), .hdd_led(),
  .img_mounted(img_mounted), .img_wp(1'b0), .img_size(img_size), .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout), .sd_buff_din(sd_buff_din), .sd_buff_wr(sd_buff_wr),
  .POD_ROM_WE(prom_we), .POD_ROM_A(prom_a), .POD_ROM_D(prom_d), .HD_PRESENT(hd_present), .HD_TGL(hd_tgl), .HD_SIZE0(hd_size), .HD_SIZE1(32'd0), .HD_RD(hd_rd), .HD_WR(hd_wr), .HD_UNIT(), .HD_LBA(hd_lba), .HD_ACK(hd_ack), .HD_DIN(hd_din),
  .KBD_OUT_DATA(ko), .KBD_OUT_STROBE(kos), .KBD_IN_DATA(ki), .KBD_IN_STROBE(kis), .JOYSTICK0(5'd0), .JOYSTICK1(5'd0), .AUDIO_L(), .AUDIO_R());
 acorn26_fbw fbw(.clk(clk), .rst(rst), .hold(1'b0), .ce(ce1), .en(ven), .vs(~vs), .mono(hm), .mono_dot(vr[3]), .rgb565({vr, vr[3], vg, vg[3:2], vb, vb[3]}), .geo(geo), .overruns(), .skipped(),
  .fb_base(32'h01800000), .fb_stride(32'h00100000), .ui_clk(clk), .ui_rst(rst), .e_addr(fw_a), .e_cmd(), .e_en(fw_en), .e_rdy(1'b1), .e_wdf_data(fw_d), .e_wdf_mask(), .e_wdf_wren(), .latest(), .seq(), .frames(vframes));
 acorn26_kart kart(.clk(clk), .rst(rst), .hold(1'b0), .arm_data(ko), .arm_stb(kos), .kbd_data(ki), .kbd_stb(kis), .keys(keys), .cpu_clk(clk), .rk_we(1'b0), .rk_wdata(8'd0), .rk_room(), .m_dx(m_dx), .m_dy(m_dy), .m_tgl(m_tgl), .m_btn(m_btn), .stat());
 acorn26_cmos cmosr(.clk(clk), .rst(rst), .scl(ick), .sda_o(ido), .sda_i(idi), .a_addr(8'd0), .a_wdata(8'd0), .a_tgl(1'b0), .a_rdata(), .cnt());
 acorn26_mem mem(.clk(clk), .rst(rst), .flush(rst), .hold(1'b0), .cpu_wait(4'd0), .stb(mstb), .cyc(mcyc), .we(mwe), .sel(msel), .adr(madr), .wdat(mdo), .dma(mdma), .ack(mack), .rdat(mdi), .st_rd(), .st_miss(), .st_wr(), .st_vrestart(), .st_vwait(), .quiet(),
  .ui_clk(clk), .ui_rst(rst), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(), .c_wdf_rdy(1'b1), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid));
 // the log of the floppy controller: {1, data, 0, register, 0} a write, {3, latch A, 0} a change of latch A (tb_riscos.cpp)
 reg fsq = 0; reg [6:0] laq = 0; wire [6:0] la = {dut.floppy_inuse, dut.floppy_motor, dut.floppy_side, dut.floppy_drive}; wire fw = dut.fdc_sel & ~fsq & dut.cpu_we;
 always @(posedge clk) begin fsq <= dut.fdc_sel; if (!fw) laq <= la; end
 assign fdt_we = fw | la != laq; assign fdt_d = fw ? {4'd1, dut.cpu_dat_o[23:16], 6'd0, dut.cpu_address[3:2], 12'd0} : {4'd3, 1'b0, la, 20'd0};
 assign ck_v = dut.ARM.u_fetch.i_address_valid & ~dut.ARM.u_fetch.o_fetch_stall;
 assign ck_we = dut.ARM.u_fetch.i_write_enable;
 assign ck_c = dut.ARM.u_fetch.sel_cache;
 assign ck_flush = dut.ARM.u_fetch.i_cache_flush;
 assign ck_a = dut.ARM.u_fetch.i_address;
 assign ck_w = dut.ARM.u_fetch.i_write_data;
 assign ck_r = dut.ARM.u_fetch.o_read_data;
 assign ck_be = dut.ARM.u_fetch.i_byte_enable;
endmodule
