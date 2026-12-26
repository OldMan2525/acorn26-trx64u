`timescale 1ns/1ps
// Amber a23_core + wishbone memory model. LAT = wait states per beat (0 = combinational ack).
module tb_cpu;
  parameter LAT = 0;
  parameter CACHEON = 0;   // 1 = cache expected to be live (needs the bench-local memory_configuration.v)
  localparam MEMW = 16384;   // words (64 KB)
  reg clk = 0, rst = 1;
  always #5 clk = ~clk;

  wire [31:0] adr, dat_o; reg [31:0] dat_i; wire [3:0] sel; wire we, cyc, stb, tga;
  reg ack = 0;
  a23_core dut(.i_clk(clk), .i_reset(rst), .i_irq(1'b0), .i_firq(1'b0), .i_system_rdy(1'b1),
    .o_wb_adr(adr), .o_wb_sel(sel), .o_wb_we(we), .i_wb_dat(dat_i), .o_wb_dat(dat_o),
    .o_wb_cyc(cyc), .o_wb_stb(stb), .i_wb_ack(ack), .i_wb_err(1'b0), .o_wb_tga(tga));

  reg [31:0] mem [0:MEMW-1];
  integer i;
  initial begin
    for (i = 0; i < MEMW; i = i + 1) mem[i] = 0;
    $readmemh("smoke.hex", mem);
  end

  // ack model
  integer wcnt = 0;
  wire [13:0] widx = adr[15:2];
  always @(*) begin
    if (LAT == 0) begin ack = cyc && stb; dat_i = mem[widx]; end
    else          begin dat_i = mem[widx]; end
  end
  generate if (LAT != 0) begin : g_reg
    always @(posedge clk) begin
      ack <= 0;
      if (cyc && stb && !ack) begin
        if (wcnt == LAT-1) begin ack <= 1; wcnt <= 0; end else wcnt <= wcnt + 1;
      end
    end
  end endgenerate
  always @(posedge clk) if (ack && cyc && stb && we) begin
    if (sel[0]) mem[widx][7:0]   <= dat_o[7:0];
    if (sel[1]) mem[widx][15:8]  <= dat_o[15:8];
    if (sel[2]) mem[widx][23:16] <= dat_o[23:16];
    if (sel[3]) mem[widx][31:24] <= dat_o[31:24];
  end

  integer tr = 0; initial if (!$test$plusargs("trace")) tr = 1000;
  always @(posedge clk) if (!rst && tr < 40 && cyc && stb && ack) begin tr = tr + 1; $display("T %0t adr=%08x we=%b sel=%b", $time, adr, we, sel); end
  // bus statistics: episodes = stb rising; beats per episode
  integer beats = 0, ep_n1 = 0, ep_n4 = 0, ep_wr = 0, ep_oth = 0, cyc_hold = 0;
  integer arr_beats = 0, tot_beats = 0, tot_cycles = 0, stall_cycles = 0, burst_bad = 0;
  reg [1:0] ba [0:3];
  reg in_ep = 0, ep_we = 0; reg [31:0] ep_adr0; reg [3:0] ep_prev;
  always @(posedge clk) if (!rst) begin
    tot_cycles <= tot_cycles + 1;
    if (cyc && !stb) cyc_hold <= cyc_hold + 1;
    if (stb && !ack) stall_cycles <= stall_cycles + 1;
    if (stb && ack) begin
      tot_beats <= tot_beats + 1;
      if (!we && adr >= 32'h400 && adr < 32'h420) arr_beats <= arr_beats + 1;
      if (!in_ep) begin ep_adr0 <= adr; ep_we <= we; end
      if (beats < 4) ba[beats[1:0]] <= adr[3:2];
      beats <= beats + 1; in_ep <= 1;
    end
    if (!stb && in_ep) begin   // episode ended
      if (ep_we) ep_wr <= ep_wr + 1;
      else if (beats == 1) ep_n1 <= ep_n1 + 1;
      else if (beats == 4) begin ep_n4 <= ep_n4 + 1;
        if (ba[1] != ba[0]+2'd1 || ba[2] != ba[0]+2'd2 || ba[3] != ba[0]+2'd3) burst_bad <= burst_bad + 1; end
      else ep_oth <= ep_oth + 1;
      beats <= 0; in_ep <= 0;
    end
  end

  reg [31:0] exp [0:27];
  integer errors = 0, k;
  initial begin
    exp[0]=12; exp[1]=10; exp[2]=8; exp[3]=32'h3c; exp[4]=1; exp[5]=32'h11; exp[6]=3; exp[7]=4;
    exp[8]=32'h80; exp[9]=2; exp[10]=32'hFFFFFFFF; exp[11]=32'h20000010; exp[12]=42; exp[13]=142;
    exp[14]=32'h33; exp[15]=32'h00AB0000; exp[16]=32'h8000; exp[17]=1; exp[18]=4; exp[19]=32'h620c;
    exp[20]=32'h77; exp[21]=32'hAAAA; exp[22]=32'h5555; exp[23]=32'h77; exp[24]=32'h41560300;
    exp[25]=32'hFFFFFFFF; exp[26]=1; exp[27]=144;
    repeat (10) @(posedge clk); rst = 0;
    fork
      begin : done_wait
        wait (mem[32'h7000>>2] != 0);
        repeat (20) @(posedge clk);
        disable tmo;
      end
      begin : tmo
        repeat (300000) @(posedge clk);
        $display("FAIL LAT=%0d: timeout, no signature", LAT); $finish;
      end
    join
    for (k = 0; k < 28; k = k + 1)
      if (mem[(32'h6000>>2)+k] !== exp[k]) begin
        errors = errors + 1;
        $display("  mismatch result[%0d]: got %08x exp %08x", k, mem[(32'h6000>>2)+k], exp[k]);
      end
    if (mem[32'h7000>>2] !== 32'hC0FFEE90) begin errors = errors + 1;
      $display("  signature got %08x exp C0FFEE90", mem[32'h7000>>2]); end
    if (CACHEON ? (arr_beats > 8) : (arr_beats != 32)) begin errors = errors + 1;
      $display("  array bus reads=%0d (CACHEON=%0d: expect <=8 when on, exactly 32 when off)", arr_beats, CACHEON); end
    if (burst_bad != 0) begin errors = errors + 1; $display("  burst order bad x%0d", burst_bad); end
    $display("STATS LAT=%0d cycles=%0d beats=%0d single_rd=%0d burst4_rd=%0d wr=%0d other=%0d array_rd_beats=%0d stall_cyc=%0d cyc_hold_no_stb=%0d",
             LAT, tot_cycles, tot_beats, ep_n1, ep_n4, ep_wr, ep_oth, arr_beats, stall_cycles, cyc_hold);
    if (errors == 0) $display("PASS LAT=%0d sig=%08x", LAT, mem[32'h7000>>2]);
    else             $display("FAIL LAT=%0d errors=%0d", LAT, errors);
    $finish;
  end
endmodule
