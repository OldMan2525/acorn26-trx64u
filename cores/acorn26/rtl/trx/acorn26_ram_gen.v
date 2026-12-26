// Xilinx-inferable replacements for the Altera altsyncram wrappers of the vendored
// Archie_MiSTer machine (rtl/src/amber/sram_byte_en.v, sram_line_en.v, rtl/src/ide.v's dpram).
// Same module names and ports; the upstream altsyncram files are NOT read by our build.
// Registered read (one clock latency), write-first per byte like "NEW_DATA_NO_NBE_READ".

module sram_byte_en #(
    parameter DATA_WIDTH    = 128,
    parameter ADDRESS_WIDTH = 7
)(
    input                         i_clk,
    input  [DATA_WIDTH-1:0]       i_write_data,
    input                         i_write_enable,
    input  [ADDRESS_WIDTH-1:0]    i_address,
    input  [DATA_WIDTH/8-1:0]     i_byte_enable,
    output reg [DATA_WIDTH-1:0]   o_read_data
);
    (* ram_style = "block" *) reg [DATA_WIDTH-1:0] mem [0:(1<<ADDRESS_WIDTH)-1];
    integer i;
    initial for (i = 0; i < (1<<ADDRESS_WIDTH); i = i + 1) mem[i] = {DATA_WIDTH{1'b0}};
    genvar b;
    generate
        for (b = 0; b < DATA_WIDTH/8; b = b + 1) begin : g_byte
            always @(posedge i_clk) begin
                if (i_write_enable && i_byte_enable[b]) begin
                    mem[i_address][b*8 +: 8] <= i_write_data[b*8 +: 8];
                    o_read_data[b*8 +: 8]    <= i_write_data[b*8 +: 8];
                end else
                    o_read_data[b*8 +: 8]    <= mem[i_address][b*8 +: 8];
            end
        end
    endgenerate
endmodule

module sram_line_en #(
    parameter DATA_WIDTH         = 128,
    parameter ADDRESS_WIDTH      = 7,
    parameter INITIALIZE_TO_ZERO = 0
)(
    input                         i_clk,
    input  [ADDRESS_WIDTH-1:0]    i_address,
    input  [DATA_WIDTH-1:0]       i_write_data,
    input                         i_write_enable,
    output reg [DATA_WIDTH-1:0]   o_read_data
);
    (* ram_style = "block" *) reg [DATA_WIDTH-1:0] mem [0:(1<<ADDRESS_WIDTH)-1];
    integer i;
    initial for (i = 0; i < (1<<ADDRESS_WIDTH); i = i + 1) mem[i] = {DATA_WIDTH{1'b0}};
    always @(posedge i_clk) begin
        if (i_write_enable) begin
            mem[i_address] <= i_write_data;
            o_read_data    <= i_write_data;
        end else
            o_read_data    <= mem[i_address];
    end
endmodule

// True dual port, one clock, read-first (upstream was altsyncram BIDIR_DUAL_PORT on one clock).
module dpram #(parameter AW = 8, parameter DW = 8)(
    input               clock,
    input  [AW-1:0]     address_a,
    input  [DW-1:0]     data_a,
    input               wren_a,
    output reg [DW-1:0] q_a,
    input  [AW-1:0]     address_b,
    input  [DW-1:0]     data_b,
    input               wren_b,
    output reg [DW-1:0] q_b
);
    (* ram_style = "block" *) reg [DW-1:0] mem [0:(1<<AW)-1];
    integer i;
    initial for (i = 0; i < (1<<AW); i = i + 1) mem[i] = {DW{1'b0}};
    always @(posedge clock) begin
        if (wren_a) mem[address_a] <= data_a;
        q_a <= mem[address_a];
    end
    always @(posedge clock) begin
        if (wren_b) mem[address_b] <= data_b;
        q_b <= mem[address_b];
    end
endmodule
