// SPDX-License-Identifier: GPL-3.0-or-later
// S4 (D28): the Archimedes' CMOS RAM and clock chip (PCF8583, I2C address A0): MiSTer's EEPROM_24C0x as the slave in front of 256 bytes, as Archie_MiSTer
// does it. Bytes 00-0F are the chip's clock registers, which the app writes once a second (no counter here); 10-FF the CMOS RAM.
// The app reaches every byte through a_addr / a_wdata / a_tgl (quasi static: at least 0.2 us between a write and the next change, the app waits 1 us) and
// a_rdata. cnt changes with every byte 10-FF the machine really changed: the app then saves the file.
// Two copies of the 256 bytes, one write port, one read port each: block RAM (tools/s4_synth.tcl proves it with Vivado).
`timescale 1ns / 1ps
module acorn26_cmos (
    input  wire       clk,
    input  wire       rst,                      // the machine's reset: the I2C side only, the bytes stay
    input  wire       scl,
    input  wire       sda_o,                    // from the machine
    output wire       sda_i,                    // to the machine: the wired AND of the bus
    input  wire [7:0] a_addr,
    input  wire [7:0] a_wdata,
    input  wire       a_tgl,
    output wire [7:0] a_rdata,
    output reg  [7:0] cnt = 8'd0
);
    (* ram_style = "block" *) reg [7:0] ram_m [0:255];
    (* ram_style = "block" *) reg [7:0] ram_a [0:255];
    reg  [1:0] div = 2'd0;
    wire       ce = div == 2'd0;
    wire       sda_s, e_wr, e_rd;
    wire [7:0] e_a, e_d;
    reg  [7:0] qm = 8'd0, qa = 8'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] t = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [7:0] aa1 = 8'd0, aa2 = 8'd0;
    reg        pend = 1'b0;
    wire       m_we = ce & e_wr;
    wire       a_we = pend & ~m_we;
    reg        we = 1'b0;
    reg  [7:0] wa = 8'd0, wd = 8'd0;
    integer i;
    initial for (i = 0; i < 256; i = i + 1) begin ram_m[i] = 8'd0; ram_a[i] = 8'd0; end

    assign sda_i = sda_o & sda_s;
    assign a_rdata = qa;
    EEPROM_24C0x i2c (
        .type_24C01(1'b0), .clk(clk), .ce(ce), .reset(rst), .SCL(scl), .SDA_in(sda_o), .SDA_out(sda_s), .E_id(3'd0), .WC_n(1'b0),
        .data_from_ram(qm), .data_to_ram(e_d), .ram_addr(e_a), .ram_read(e_rd), .ram_write(e_wr), .ram_done(1'b1)
    );
    always @(posedge clk) if (we) ram_m[wa] <= wd;
    always @(posedge clk) qm <= ram_m[e_a];
    always @(posedge clk) if (we) ram_a[wa] <= wd;
    always @(posedge clk) qa <= ram_a[aa2];
    always @(posedge clk) begin
        div <= div + 2'd1;
        t <= {t[1:0], a_tgl};
        aa1 <= a_addr; aa2 <= aa1;
        if (t[2] ^ t[1]) pend <= 1'b1;
        else if (a_we) pend <= 1'b0;
        we <= m_we | a_we;
        wa <= m_we ? e_a : aa2;
        wd <= m_we ? e_d : a_wdata;
        if (m_we && e_a >= 8'h10 && e_d != qm) cnt <= cnt + 8'd1;
    end
endmodule
