// S2 system bench: archimedes_top + acorn26_clocks/vce/ace (sim clocks) + acorn26_mem + DDR2 model (c_* port, ui_clk 75 MHz).
// The program is in the ROM area of the model (machine 0x400000). Done when the signature appears at RAM 0x7000 in the model.
`timescale 1ns / 1ps
module tb_sys;
    parameter CW = 0;                        // acorn26_mem cpu_wait
    parameter TMO = 3000000;                 // clk_sys cycles
    localparam LINES = 24'h60000;            // 6 MB of machine address space (RAM 4 MB + ROM 2 MB), in 16-byte lines
    reg cpu_clk = 0, ui_clk = 0;
    always #5 cpu_clk = ~cpu_clk;
    always #6.667 ui_clk = ~ui_clk;
    wire clk_sys, clk_pix, locked, rst_sys, rst_pix;
    acorn26_clocks clks(.cpu_clk(cpu_clk), .rst_in(1'b0), .clk_sys(clk_sys), .clk_pix(clk_pix), .locked(locked), .rst_sys(rst_sys), .rst_pix(rst_pix));

    wire [1:0] selpix, baseclk; wire hires_mono, cepix, cevid, ceaud;
    acorn26_vce vce(.clk_pix(clk_pix), .rst_pix(rst_pix), .baseclk(baseclk), .selpix(selpix), .hires_mono(hires_mono), .cepix(cepix), .cevid(cevid));
    acorn26_ace ace(.clk_sys(clk_sys), .baseclk(baseclk), .ceaud(ceaud));

    wire mcyc, mstb, mwe, mack; wire [3:0] msel; wire [2:0] mcti; wire [23:2] madr; wire [1:0] mdma; wire [31:0] mdi, mdo;
    wire [31:0] sd_lba, sd_buff_din, ide_dummy; wire [1:0] sd_rd, sd_wr; wire [15:0] AUDIO_L, AUDIO_R;
    wire [7:0] kbd_o; wire kbd_s, i2c_do, i2c_ck, fdd_led, hdd_led, hs, vs, ven; wire [3:0] vr, vg, vb; wire [1:0] vsp;
    archimedes_top #(.CLKCPU(42000000)) dut (
        .CLKCPU_I(clk_sys), .CLKPIX_I(clk_pix), .CEPIX_I(cepix), .CEVID_I(cevid), .SELPIX_O(selpix), .HIRES_MONO_O(hires_mono),
        .CLKAUD_I(clk_sys), .CEAUD_I(ceaud),
        .RESET_I(rst_sys), .RESET_VIDEO_I(rst_pix), .RESET_VIDEO_CPU_I(rst_sys), .RESET_COMMAND_I(rst_pix),
        .MEM_CYC_O(mcyc), .MEM_STB_O(mstb), .MEM_WE_O(mwe), .MEM_ACK_I(mack), .MEM_ERR_I(1'b0), .MEM_RTY_I(1'b0),
        .MEM_SEL_O(msel), .MEM_CTI_O(mcti), .MEM_ADDR_O(madr), .MEM_DMA_O(mdma), .MEM_DAT_I(mdi), .MEM_DAT_O(mdo),
        .HSYNC(hs), .VSYNC(vs), .VIDEO_R(vr), .VIDEO_G(vg), .VIDEO_B(vb), .VIDEO_EN(ven),
        .VIDBASECLK_O(baseclk), .VIDSYNCPOL_O(vsp),
        .I2C_DOUT(i2c_do), .I2C_DIN(1'b1), .I2C_CLOCK(i2c_ck), .fdd_led(fdd_led), .hdd_led(hdd_led),
        .img_mounted(2'b00), .img_wp(1'b1), .img_size(32'd0), .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(1'b0),
        .sd_buff_addr(8'd0), .sd_buff_dout(16'd0), .sd_buff_din(sd_buff_din), .sd_buff_wr(1'b0),
        .POD_ROM_WE(1'b0), .POD_ROM_A(14'd0), .POD_ROM_D(8'd0), .HD_PRESENT(2'b00), .HD_TGL(2'b00), .HD_SIZE0(32'd0), .HD_SIZE1(32'd0), .HD_ACK(1'b0),
        .KBD_OUT_DATA(kbd_o), .KBD_OUT_STROBE(kbd_s), .KBD_IN_DATA(8'd0), .KBD_IN_STROBE(1'b0),
        .JOYSTICK0(5'd0), .JOYSTICK1(5'd0), .AUDIO_L(AUDIO_L), .AUDIO_R(AUDIO_R));

    reg memrst = 1; initial begin #100 memrst = 0; end
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en, c_wdf_wren; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask;
    reg c_rdy = 0; reg [127:0] c_rd_data = 0; reg c_rd_valid = 0;
    wire quiet; wire [31:0] st_rd, st_miss, st_wr, st_vrestart, st_vwait;
    acorn26_mem mem (.clk(clk_sys), .rst(memrst), .flush(rst_sys), .hold(1'b0), .cpu_wait(CW[3:0]),
        .stb(mstb), .cyc(mcyc), .we(mwe), .sel(msel), .adr(madr), .wdat(mdo), .dma(mdma), .ack(mack), .rdat(mdi),
        .st_rd(st_rd), .st_miss(st_miss), .st_wr(st_wr), .st_vrestart(st_vrestart), .st_vwait(st_vwait), .quiet(quiet),
        .ui_clk(ui_clk), .ui_rst(1'b0), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data),
        .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(1'b1), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid));

    // ---------------- DDR2 model
    reg [127:0] ddr [0:LINES-1];
    integer seed = 7, ucyc = 0, i, nrd = 0, nwr = 0, rq_w = 0, rq_r = 0;
    reg [127:0] rq_d [0:63]; integer rq_t [0:63];
    function [23:0] dline(input [26:0] a);
        reg [26:0] o;
        begin
            o = (a - 27'h1000000) >> 3;
            if (a < 27'h1000000 || o >= LINES) begin $display("FAIL c_addr %h outside the model", a); $finish; end
            dline = o[23:0];
        end
    endfunction
    always @(posedge ui_clk) begin
        ucyc <= ucyc + 1;
        c_rd_valid <= 1'b0;
        if (c_en && c_rdy) begin
            if (c_cmd == 3'b000) begin
                if (!c_wdf_wren) begin $display("FAIL write without data"); $finish; end
                for (i = 0; i < 16; i = i + 1) if (!c_wdf_mask[i]) ddr[dline(c_addr)][8*i +: 8] = c_wdf_data[8*i +: 8];
                nwr = nwr + 1;
            end else begin
                rq_d[rq_w % 64] = ddr[dline(c_addr)];
                rq_t[rq_w % 64] = ucyc + 12 + ($random(seed) & 15);
                rq_w = rq_w + 1; nrd = nrd + 1;
                if (rq_w - rq_r > 6) begin $display("FAIL %0d reads outstanding", rq_w - rq_r); $finish; end
            end
        end
        c_rdy <= (($random(seed) & 3) != 0);
        if (rq_r != rq_w && rq_t[rq_r % 64] <= ucyc) begin
            c_rd_valid <= 1'b1; c_rd_data <= rq_d[rq_r % 64]; rq_r = rq_r + 1;
        end
    end

    // ---------------- bus monitor
    integer ncyc = 0, tr = 0, dma_v = 0, dma_c = 0, dma_s = 0, cpu_cyc = 0;
    reg pstb = 0;
    always @(posedge clk_sys) begin
        ncyc <= ncyc + 1;
        pstb <= mstb & mcyc & ~mack;
        if (mstb && mcyc && !pstb && !(mack)) begin       // start of a cycle (approximate: first clock of stb without ack)
            case (mdma) 2'd1: dma_v = dma_v + 1; 2'd2: dma_c = dma_c + 1; 2'd3: dma_s = dma_s + 1; default: cpu_cyc = cpu_cyc + 1; endcase
        end
        if ($test$plusargs("trace") && tr < 60 && mstb && mcyc && mack) begin
            tr = tr + 1; $display("T %0t adr=%06x we=%b dma=%0d sel=%b dat_o=%08x dat_i=%08x", $time, {madr, 2'b00}, mwe, mdma, msel, mdo, mdi);
        end
    end

    // ---------------- ROM image + check
    reg [31:0] rom [0:65535];
    reg [31:0] exp [0:27];
    integer errors = 0, k, w, done = 0, t_done;
    function [31:0] rdw(input [23:0] a);     // machine physical byte address -> word from the model
        reg [127:0] l;
        begin l = ddr[a >> 4]; rdw = l[32*a[3:2] +: 32]; end
    endfunction
    initial begin
        exp[0]=12; exp[1]=10; exp[2]=8; exp[3]=32'h3c; exp[4]=1; exp[5]=32'h11; exp[6]=3; exp[7]=4;
        exp[8]=32'h80; exp[9]=2; exp[10]=32'hFFFFFFFF; exp[11]=32'h20000010; exp[12]=42; exp[13]=142;
        exp[14]=32'h33; exp[15]=32'h00AB0000; exp[16]=32'h2008000; exp[17]=1; exp[18]=4; exp[19]=32'h200620c;
        exp[20]=32'h77; exp[21]=32'hAAAA; exp[22]=32'h5555; exp[23]=32'h77; exp[24]=32'h41560300;
        exp[25]=32'hFFFFFFFF; exp[26]=1; exp[27]=144;
        for (i = 0; i < LINES; i = i + 1) ddr[i] = 128'd0;
        for (i = 0; i < 65536; i = i + 1) rom[i] = 0;
        $readmemh("rom.hex", rom);
        for (i = 0; i < 65536; i = i + 1) ddr[(24'h400000 >> 4) + (i >> 2)][32*(i & 3) +: 32] = rom[i];
        wait (!rst_sys && locked);
        fork
            begin : dw
                while (rdw(24'h7000) == 0) @(posedge clk_sys);
                t_done = ncyc;
                repeat (200) @(posedge clk_sys);
                disable tmo;
            end
            begin : tmo
                repeat (TMO) @(posedge clk_sys);
                $display("FAIL CW=%0d: timeout, no signature (cycles=%0d)", CW, ncyc); $finish;
            end
        join
        for (k = 0; k < 28; k = k + 1)
            if (rdw(24'h6000 + 4*k) !== exp[k]) begin errors = errors + 1;
                $display("  mismatch result[%0d]: got %08x exp %08x", k, rdw(24'h6000 + 4*k), exp[k]); end
        if (rdw(24'h7000) !== 32'hC0FFEE90) begin errors = errors + 1; $display("  signature got %08x", rdw(24'h7000)); end
        $display("STATS CW=%0d st_rd=%0d st_miss=%0d st_wr=%0d st_vrestart=%0d st_vwait=%0d", CW, st_rd, st_miss, st_wr, st_vrestart, st_vwait);
        $display("DMA bursts: video=%0d cursor=%0d sound=%0d, cpu cycles=%0d, ddr_rd=%0d ddr_wr=%0d, run time to signature = %0d clk_sys cycles", dma_v, dma_c, dma_s, cpu_cyc, nrd, nwr, t_done);
        if (errors == 0) $display("PASS CW=%0d", CW); else $display("FAIL CW=%0d errors=%0d", CW, errors);
        $finish;
    end
endmodule
