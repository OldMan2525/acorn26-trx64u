// SPDX-License-Identifier: GPL-3.0-or-later
// acorn26: the machine's clocks (S2, D15). Written for this project.
//
// One PLLE2 from the host's cpu_clk (100 MHz, a global clock): VCO 1260 MHz (M 63, D 5, PFD 20 MHz),
//   clk_sys = VCO / 30 = 42.000 MHz   the machine (a23, MEMC, IOC, FDC, VIDC's register side, audio): upstream's CLKCPU,
//                                     IOC's 2 MHz / 7 MHz dividers (ioc.v: /21, /6) assume exactly 42 MHz
//   clk_pix = VCO / 13 = 96.923 MHz   VIDC's pixel side; the pixel and VIDC-timing enables come from phase accumulators
//                                     (exact average rates, jitter harmless behind the frame buffer, D6), up to 96 MHz for
//                                     mode 23's one-dot-per-enable serializer (upstream's 96 MHz video PLL profile 3)
// The System Mode's moving sys_clk is not used: the machine's rates do not follow the HDMI mode (D5).
// The PLL is the only one of the core; the host uses 4 MMCMs and 2 PLLs of the XC7A50T's 5 + 5.
`timescale 1ns / 1ps
module acorn26_clocks (
    input  wire cpu_clk,            // 100 MHz
    input  wire rst_in,             // any clock: holds both resets (cpu_rst, the app's reset hold)
    output wire clk_sys,
    output wire clk_pix,
    output wire locked,
    output wire rst_sys,            // synchronous to clk_sys, high for >= 4 clocks after locked and rst_in low
    output wire rst_pix             // synchronous to clk_pix
);
`ifdef ACORN26_SIM_CLOCKS
    // bench: ideal clocks (periods in ns, 1 ps resolution)
    reg cs = 1'b0, cp = 1'b0;
    always #11.905 cs = ~cs;        // 42.0 MHz
    always #5.159  cp = ~cp;        // 96.92 MHz
    assign clk_sys = cs;
    assign clk_pix = cp;
    reg lk = 1'b0;
    initial #200 lk = 1'b1;
    assign locked = lk;
`else
    wire fb, a26_pll_sys, a26_pll_pix;   // names = the generated clocks' names (acorn26.xdc)
    PLLE2_BASE #(
        .BANDWIDTH("OPTIMIZED"), .CLKIN1_PERIOD(10.0), .DIVCLK_DIVIDE(5), .CLKFBOUT_MULT(63), .CLKFBOUT_PHASE(0.0),
        .CLKOUT0_DIVIDE(30), .CLKOUT0_DUTY_CYCLE(0.5), .CLKOUT0_PHASE(0.0),
        .CLKOUT1_DIVIDE(13), .CLKOUT1_DUTY_CYCLE(0.5), .CLKOUT1_PHASE(0.0),
        .STARTUP_WAIT("FALSE")
    ) pll (
        .CLKIN1(cpu_clk), .CLKFBIN(fb), .CLKFBOUT(fb), .RST(1'b0), .PWRDWN(1'b0), .LOCKED(locked),
        .CLKOUT0(a26_pll_sys), .CLKOUT1(a26_pll_pix), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5()
    );
    BUFG b0 (.I(a26_pll_sys), .O(clk_sys));
    BUFG b1 (.I(a26_pll_pix), .O(clk_pix));
`endif

    // resets: asynchronous assert, synchronous release
    wire hold = rst_in | ~locked;
    (* ASYNC_REG = "TRUE" *) reg [3:0] rs = 4'hF;
    (* ASYNC_REG = "TRUE" *) reg [3:0] rp = 4'hF;
    always @(posedge clk_sys or posedge hold) if (hold) rs <= 4'hF; else rs <= {rs[2:0], 1'b0};
    always @(posedge clk_pix or posedge hold) if (hold) rp <= 4'hF; else rp <= {rp[2:0], 1'b0};
    assign rst_sys = rs[3];
    assign rst_pix = rp[3];
endmodule

// VIDC's pixel enables in clk_pix (96.923 MHz), as upstream's Archie.sv makes them from its reprogrammed video PLL:
// cepix = cevid at the pixel rate that VIDC's control register (selpix = CR[1:0]: base / 3, / 2, / 1.5, / 1) and the
// base clock latch (baseclk: 0 and 3 = 24 MHz, 1 = 25.175 MHz, 2 = 36 MHz) select; in mode 23 (hires_mono) cepix at
// 96 MHz (one monochrome dot each) and cevid every fourth cepix (24 MHz). Upstream's table has 1,200,000 for base 2 / 3:
// a typo of 12,000,000 (36 MHz / 3), fixed here. Increments: round(rate * 2^32 / (1260 MHz / 13)).
module acorn26_vce (
    input  wire       clk_pix,
    input  wire       rst_pix,
    input  wire [1:0] baseclk,      // any clock (latch C), synchronised here
    input  wire [1:0] selpix,       // VIDC CR[1:0], any clock
    input  wire       hires_mono,   // any clock
    output reg        cepix = 1'b0,
    output reg        cevid = 1'b0
);
    (* ASYNC_REG = "TRUE" *) reg [4:0] s1 = 5'd0, s2 = 5'd0;
    always @(posedge clk_pix) begin s1 <= {hires_mono, baseclk, selpix}; s2 <= s1; end
    wire hires = s2[4];
    reg [31:0] inc = 32'd0;
    always @(posedge clk_pix) begin
        if (hires) inc <= 32'hFD8FD8FE;                    // 96 MHz
        else case (s2[3:0])
            4'h0, 4'hC: inc <= 32'h15215215;              //  8 MHz
            4'h1, 4'hD: inc <= 32'h1FB1FB20;              // 12 MHz
            4'h2, 4'hE: inc <= 32'h2A42A42A;              // 16 MHz
            4'h3, 4'hF: inc <= 32'h3F63F63F;              // 24 MHz
            4'h4:       inc <= 32'h162A26C9;              //  8.391666 MHz
            4'h5:       inc <= 32'h213F3A5A;              // 12.5875 MHz
            4'h6:       inc <= 32'h2C544DBF;              // 16.783333 MHz
            4'h7:       inc <= 32'h427E74B4;              // 25.175 MHz
            4'h8:       inc <= 32'h1FB1FB20;              // 12 MHz
            4'h9:       inc <= 32'h2F8AF8B0;              // 18 MHz
            4'hA:       inc <= 32'h3F63F63F;              // 24 MHz
            default:    inc <= 32'h5F15F15F;              // 36 MHz
        endcase
    end
    reg [31:0] acc = 32'd0;
    reg [1:0]  ph = 2'd0;
    wire [32:0] nxt = {1'b0, acc} + {1'b0, inc};
    always @(posedge clk_pix) begin
        if (rst_pix) begin
            acc <= 32'd0; ph <= 2'd0; cepix <= 1'b0; cevid <= 1'b0;
        end else begin
            acc <= nxt[31:0];
            cepix <= nxt[32];
            if (hires) begin
                if (nxt[32]) ph <= ph + 2'd1;
                cevid <= nxt[32] & (ph == 2'd3);
            end else begin
                ph <= 2'd0;
                cevid <= nxt[32];
            end
        end
    end
endmodule

// VIDC's sound enable in clk_sys (42 MHz), upstream's aratio: 1 MHz for base clocks 0 and 3, 1.048958 MHz for 1 (25.175),
// 1.5 MHz for 2 (36 MHz). Increments: round(rate * 2^32 / 42 MHz).
module acorn26_ace (
    input  wire       clk_sys,
    input  wire [1:0] baseclk,      // clk_sys (latch C)
    output reg        ceaud = 1'b0
);
    reg [31:0] acc = 32'd0, inc = 32'h06186186;
    always @(posedge clk_sys) begin
        inc <= baseclk == 2'd1 ? 32'h0664C62A : baseclk == 2'd2 ? 32'h09249249 : 32'h06186186;
        {ceaud, acc} <= {1'b0, acc} + {1'b0, inc};
    end
endmodule
