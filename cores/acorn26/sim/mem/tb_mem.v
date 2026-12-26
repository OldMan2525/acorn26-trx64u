// acorn26_mem bench: a MEMC-like master (CPU reads/writes, video/cursor/sound DMA bursts) in clk_sys 42 MHz against a DDR2 model on
// the c_* port in ui_clk 75 MHz (random c_rdy, in-order reads with random latency, a write is visible to every later command).
// Every read word is checked against a reference memory updated at each write's ack. Also: a flush while the "app" rewrites the
// DDR2 (ROM load), the pacer, and the video stream's latency once it runs.  iverilog -g2012.
`timescale 1ns / 1ps
module tb;
    parameter N = 20000;                  // bus cycles
    parameter SEED = 1;
    localparam LINES = 16384;             // modelled window: 256 KB from machine address 0, and the same from 0x400000 (ROM)
    reg clk = 0, ui_clk = 0;
    always #11.905 clk = ~clk;
    always #6.667 ui_clk = ~ui_clk;

    reg rst = 1, flush = 1, hold = 0;
    reg [3:0] cpu_wait = 0;
    reg stb = 0, cyc = 0, we = 0;
    reg [3:0] sel = 0;
    reg [23:2] adr = 0;
    reg [31:0] wdat = 0;
    reg [1:0] dma = 0;
    wire ack; wire [31:0] rdat;
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en, c_wdf_wren; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask;
    reg c_rdy = 0; reg [127:0] c_rd_data = 0; reg c_rd_valid = 0;
    wire quiet;
    wire [31:0] st_rd, st_miss, st_wr, st_vrestart, st_vwait;
    acorn26_mem dut (.clk(clk), .rst(rst), .flush(flush), .hold(hold), .cpu_wait(cpu_wait),
        .stb(stb), .cyc(cyc), .we(we), .sel(sel), .adr(adr), .wdat(wdat), .dma(dma), .ack(ack), .rdat(rdat),
        .st_rd(st_rd), .st_miss(st_miss), .st_wr(st_wr), .st_vrestart(st_vrestart), .st_vwait(st_vwait), .quiet(quiet),
        .ui_clk(ui_clk), .ui_rst(1'b0), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data),
        .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(1'b1), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid));

    // ---------------------------------------------------------------- DDR2 model (two regions of LINES lines)
    reg [127:0] ddr [0:2*LINES-1];
    function integer dline(input [26:0] a);                          // c_addr -> model line
        reg [26:0] o;
        begin
            o = (a - 27'h1000000) >> 3;                               // machine line (16 bytes)
            if (o < LINES) dline = o;
            else if (o >= 27'h40000 && o < 27'h40000 + LINES) dline = LINES + (o - 27'h40000);
            else begin $display("FAIL c_addr %h outside the model", a); $finish; end
        end
    endfunction
    reg [127:0] rq_d [0:63]; integer rq_t [0:63]; integer rq_w = 0, rq_r = 0;
    integer ucyc = 0, last_ret = 0, i, nrd = 0, nwr = 0;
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

    // ---------------------------------------------------------------- reference and master
    reg [31:0] refm [0:8*LINES-1];                                     // words
    integer seed = SEED;
    function integer rw(input [23:2] a);                              // word address -> model word
        rw = (a[23:22] == 2'b01) ? 4*LINES + a[17:2] : a[17:2];
    endfunction
    task init_mem(input integer salt);
        integer l, w;
        for (l = 0; l < 2*LINES; l = l + 1) for (w = 0; w < 4; w = w + 1) begin
            refm[4*l + w] = (l * 32'h9E3779B1) ^ (w << 28) ^ salt;
            ddr[l][32*w +: 32] = refm[4*l + w];
        end
    endtask
    integer errs = 0, cyc_n = 0, vlat_max = 0, vlat_sum = 0, vlat_n = 0, cpu_lat_sum = 0, cpu_n = 0;
    task bus_read(input [23:2] a, input [1:0] kind, output integer lat);
        integer n, t0; reg [1:0] w;
        begin
            @(posedge clk); #1;
            stb = 1; cyc = 1; we = 0; adr = a; dma = kind; sel = 4'hF; t0 = cyc_n; lat = -1;
            n = 0; w = a[3:2];
            while (n < 4) begin
                @(posedge clk);
                if (ack) begin
                    if (n == 0) lat = cyc_n - t0;
                    if (rdat !== refm[rw({a[23:4], w})]) begin
                        errs = errs + 1;
                        if (errs < 10) $display("FAIL read %h kind %0d beat %0d: %h want %h", {a[23:4], w, 2'b00}, kind, n, rdat, refm[rw({a[23:4], w})]);
                    end
                    w = w + 1; n = n + 1;
                end
                if (cyc_n - t0 > 4000) begin $display("FAIL read %h kind %0d hangs", {a, 2'b00}, kind); $finish; end
            end
            #1; stb = 0; cyc = 0;
            @(posedge clk); #1;
            if (ack) begin $display("FAIL a fifth ack"); errs = errs + 1; end
        end
    endtask
    task bus_write(input [23:2] a, input [31:0] d, input [3:0] s);
        integer t0, b;
        begin
            @(posedge clk); #1;
            stb = 1; cyc = 1; we = 1; adr = a; wdat = d; sel = s; dma = 0; t0 = cyc_n;
            @(posedge clk);
            while (!ack) begin @(posedge clk); if (cyc_n - t0 > 4000) begin $display("FAIL write hangs"); $finish; end end
            for (b = 0; b < 4; b = b + 1) if (s[b]) refm[rw(a)][8*b +: 8] = d[8*b +: 8];
            #1; stb = 0; cyc = 0; we = 0;
            @(posedge clk); #1;
            if (ack) begin $display("FAIL a second write ack"); errs = errs + 1; end
        end
    endtask
    always @(posedge clk) cyc_n <= cyc_n + 1;

    integer n, lat, op, vl, cl, hot, rom, b;
    reg [23:2] a;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = SEED;
        init_mem(0);
        repeat (20) @(posedge clk); #1 rst = 0;
        repeat (10) @(posedge clk); #1 flush = 0;
        repeat (2100) @(posedge clk);
        vl = 32'h1000 >> 4; cl = 0;
        for (n = 0; n < N; n = n + 1) begin
            op = $random(seed) & 255;
            hot = $random(seed) & 63;                                  // a hot set of 64 lines and conflicting aliases 32 KB apart
            rom = (($random(seed) & 7) == 0);
            b = (rom ? 32'h400000 : 0) | ((($random(seed) & 3) == 0) ? 32'h8000 : 0) | ((($random(seed) & 7) == 0) ? 32'h10000 : 0) | (hot << 4);
            a = b[23:2];
            a[3:2] = $random(seed);
            if (op < 100) begin                                       // CPU read
                bus_read(a, 2'd0, lat); cpu_lat_sum = cpu_lat_sum + lat; cpu_n = cpu_n + 1;
            end else if (op < 150) begin                              // CPU write (RAM)
                a[23:22] = 2'b00;
                bus_write(a, $random(seed), ($random(seed) & 15) | (($random(seed) & 1) ? 4'hF : 4'h0));
            end else if (op < 220) begin                              // video DMA: the next line of the stream
                bus_read({vl[19:0], 2'b00}, 2'd1, lat);
                if (n > 200) begin vlat_sum = vlat_sum + lat; vlat_n = vlat_n + 1; if (lat > vlat_max && cl > 8) vlat_max = lat; end
                vl = vl + 1; cl = cl + 1;
                if (vl == (32'h1000 + 32'h8000) >> 4 || ($random(seed) & 511) == 0) begin vl = 32'h1000 >> 4; cl = 0; end
            end else if (op < 235) begin                              // CPU write into the screen, just ahead of the stream
                b = ((vl + ($random(seed) & 3)) << 4) | (($random(seed) & 3) << 2); bus_write(b[23:2], $random(seed), 4'hF);
            end else if (op < 245) begin                              // cursor / sound DMA
                b = ($random(seed) & 255) << 4; bus_read(b[23:2], 2'd2 + ($random(seed) & 1), lat);
            end else begin                                            // a sequential CPU run (instruction fetch)
                a[3:2] = 0;
                for (i = 0; i < 6; i = i + 1) begin bus_read(a, 2'd0, lat); cpu_lat_sum = cpu_lat_sum + lat; cpu_n = cpu_n + 1; a = a + 4; end
            end
            if (n == N / 2) begin                                     // reset + flush while the app writes the ROM
                @(posedge clk); #1 flush = 1;
                repeat (100) @(posedge clk);
                init_mem(32'h5A5A0000);
                #1 flush = 0;
                repeat (2100) @(posedge clk);
            end
            if (n == 3 * N / 4) cpu_wait = 6;
        end
        repeat (200) @(posedge clk);
        $display("STATS ops=%0d cpu_rd=%0d miss=%0d wr=%0d vrestart=%0d vwait=%0d ddr_rd=%0d ddr_wr=%0d cpu_lat_avg=%0d.%0d video_lat_avg=%0d.%0d video_lat_max(in stream)=%0d quiet=%b",
            N, st_rd, st_miss, st_wr, st_vrestart, st_vwait, nrd, nwr, cpu_lat_sum / cpu_n, (10 * cpu_lat_sum / cpu_n) % 10,
            vlat_sum / vlat_n, (10 * vlat_sum / vlat_n) % 10, vlat_max, quiet);
        if (errs == 0 && quiet) $display("PASS"); else $display("FAIL errors=%0d", errs);
        $finish;
    end
endmodule
