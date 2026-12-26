//
// ide.sv
//
// Copyright (c) 2019 György Szombathelyi
//
// This source file is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

// altera message_off 10030
module podule_ide (
	input         clk, // system clock.
	input         reset,

	input         cpu_sel,
	input         cpu_we,
	input  [13:2] cpu_adr,
	input  [15:0] cpu_dat_i,
	output [15:0] cpu_dat_o,

	output        hdd_led,

	// acorn26 (S5, D30): the podule's ROM comes from the application, the drives are acorn26_ata.v
	input         rom_we,
	input  [13:0] rom_a,
	input   [7:0] rom_d,

	input   [1:0] hd_present,
	input   [1:0] hd_tgl,
	input  [31:0] hd_size0,
	input  [31:0] hd_size1,
	output        hd_rd,
	output        hd_wr,
	output        hd_unit,
	output [31:0] hd_lba,
	input         hd_ack,
	input   [7:0] sb_addr,
	input         sb_we,
	input  [15:0] sb_dout,
	output [15:0] hd_din
);

// RISC Developments IDE Interface in Podule 0. All FF (b2 of byte 0 set) = no podule, until the application wrote a ROM
(* ram_style = "block" *) reg [7:0] rd_rom[0:16383];
integer k;
initial for (k = 0; k < 16384; k = k + 1) rd_rom[k] = 8'hFF;
always @(posedge clk) if (rom_we) rd_rom[rom_a] <= rom_d;

wire reg_sel  = cpu_sel && cpu_adr[13:10] == 4'hA;
wire page_sel = cpu_sel && cpu_adr[13:02] == 12'h800 && cpu_we ;

reg [2:0] rd_page;
always @(posedge clk) begin 
	if (reset)         rd_page <= 0;
	else if (page_sel) rd_page <= cpu_dat_i[2:0];
end

reg [7:0] rd_rom_q;
always @(posedge clk) rd_rom_q <= rd_rom[{rd_page, cpu_adr[12:2]}];

wire [2:0]  ide_reg = cpu_adr[4:2];
wire [15:0] data_out;

assign cpu_dat_o = ~reg_sel ? {8'd0, rd_rom_q} : ((!ide_reg) ? data_out : { data_out[7:0], data_out[7:0] });

acorn26_ata ata
(
	.clk(clk), .rst(reset), .sel(reg_sel), .we(cpu_we), .a(ide_reg), .din(cpu_dat_i), .dout(data_out), .led(hdd_led),
	.present(hd_present), .m_tgl(hd_tgl), .size0(hd_size0), .size1(hd_size1),
	.s_rd(hd_rd), .s_wr(hd_wr), .s_unit(hd_unit), .s_lba(hd_lba), .s_ack(hd_ack), .s_addr(sb_addr), .s_we(sb_we), .s_dout(sb_dout), .s_din(hd_din)
);

endmodule
