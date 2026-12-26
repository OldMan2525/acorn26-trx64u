// SPDX-License-Identifier: GPL-3.0-or-later
// S5 (D30): the two IDE drives behind the podule (podule_ide.sv), in place of upstream's ide.v, whose commands MiSTer's Linux side carries out. Written for this
// project from the ATA register model; the commands are the ones the podule's driver (RISC Developments IDEFS 1.24) uses, polled, CHS only:
//   1x recalibrate, 20/21 read, 30/31 write, 40/41 verify, 50 format track (accepted, nothing changes), 7x seek, 90 diagnose, 91 set parameters (heads, sectors
//   per track), E0-E3 E5 E6 power (nothing to do), EC identify. Anything else: ABRT. A block outside the image: IDNF, before any data.
// An absent drive reads 0 everywhere: the driver writes the drive register, reads it back and says "drive not present".
// Sectors go through s_*: s_rd / s_wr with s_unit, s_lba stay until s_ack; while s_ack is high 256 words come with s_we at s_addr (read), or are taken from
// s_din (a clock after s_addr); the end of s_ack ends the sector. Four sectors of buffer: reads go ahead of the CPU, writes are taken ahead of the medium.
// A CPU access acts when it ends (sel falls), so its length does not matter.
`timescale 1ns / 1ps
module acorn26_ata (
    input  wire        clk,
    input  wire        rst,
    input  wire        sel,
    input  wire        we,
    input  wire [2:0]  a,
    input  wire [15:0] din,
    output reg  [15:0] dout,
    output wire        led,
    input  wire [1:0]  present,                 // the image of unit u is there; m_tgl[u] changes when that was (re)announced
    input  wire [1:0]  m_tgl,
    input  wire [31:0] size0,                   // 512 byte sectors
    input  wire [31:0] size1,
    output reg         s_rd = 1'b0,
    output reg         s_wr = 1'b0,
    output reg         s_unit = 1'b0,
    output reg  [31:0] s_lba = 32'd0,
    input  wire        s_ack,
    input  wire [7:0]  s_addr,
    input  wire        s_we,
    input  wire [15:0] s_dout,
    output wire [15:0] s_din
);
    localparam [7:0] MSPT = 8'd63;              // the geometry identify tells: 16 heads, 63 sectors
    // ---- the mounted images: cylinders = size / 1008, by subtraction at the announcement (at most 65,535 clocks); 91 changes heads and sectors
    (* ASYNC_REG = "TRUE" *) reg [1:0] mt0 = 2'd0, mt1 = 2'd0, mt2 = 2'd0;
    reg  [1:0]  pr = 2'd0;
    reg  [31:0] sz [0:1];
    reg  [15:0] cyls [0:1];
    reg  [4:0]  heads [0:1];
    reg  [7:0]  spt [0:1];
    reg  [31:0] dv = 32'd0;
    reg         dv_on = 1'b0, dv_u = 1'b0;
    reg  [1:0]  mnt = 2'd0;
    integer i;
    initial for (i = 0; i < 2; i = i + 1) begin sz[i] = 32'd0; cyls[i] = 16'd0; heads[i] = 5'd16; spt[i] = MSPT; end

    // ---- task file
    reg  [7:0]  cnt = 8'd1, sec = 8'd1, dh = 8'd0, err = 8'd1;
    reg  [15:0] cyl = 16'd0;
    wire        u = dh[4];
    localparam [3:0] ST_IDLE = 4'd0, ST_MUL1 = 4'd1, ST_MUL2 = 4'd2, ST_CHK = 4'd3, ST_RD = 4'd4, ST_WR = 4'd5, ST_ID = 4'd6, ST_FMT = 4'd7, ST_ERR = 4'd8;
    reg  [3:0]  st = ST_IDLE;
    reg  [7:0]  cmd = 8'd0;
    reg         xu = 1'b0;                      // the unit of the running command
    reg  [20:0] trk = 21'd0;
    reg  [31:0] lba = 32'd0;
    reg  [8:0]  left_c = 9'd0, left_s = 9'd0;   // sectors the CPU / the medium still has to do
    reg  [2:0]  full = 3'd0;                    // buffers holding data (read: for the CPU; write: for the medium)
    reg  [1:0]  bc = 2'd0, bs = 2'd0;           // the CPU's and the medium's buffer
    reg  [7:0]  wp = 8'd0;                      // the CPU's word
    reg         ack_q = 1'b0, own = 1'b0;       // own: the running s_ack belongs to this command, not to one a reset cut off
    wire        n_ok = (left_c != 9'd0);
    wire        drq = (st == ST_RD) ? (full != 3'd0) : (st == ST_WR) ? (n_ok && full != 3'd4) : (st == ST_ID || st == ST_FMT);
    wire        bsy = ((st != ST_IDLE) && !drq) || dv_on || (mnt != 2'd0);
    wire        is_err = (err != 8'd0) && (st == ST_IDLE) && e_flag;
    reg         e_flag = 1'b0;
    wire [7:0]  status = bsy ? 8'h80 : {1'b0, 1'b1, 1'b0, 1'b1, drq, 2'b00, is_err};
    assign led = (st == ST_RD) || (st == ST_WR);

    // ---- the buffer: one write port, one read port (a command goes one way)
    (* ram_style = "block" *) reg [15:0] mem [0:1023];
    reg  [15:0] mq = 16'd0;
    reg         sel_q = 1'b0, we_q = 1'b0;
    reg  [2:0]  a_q = 3'd0;
    reg  [15:0] d_q = 16'd0;
    wire        fin = sel_q & ~sel;                                         // the access ended: a_q, we_q, d_q
    wire        dat = fin && a_q == 3'd0 && drq;
    wire        cw = dat && we_q && st == ST_WR;
    wire        sw = s_ack && own && s_we && st == ST_RD;
    wire        mw = cw | sw;
    wire [9:0]  mwa = cw ? {bc, wp} : {bs, s_addr};
    wire [15:0] mwd = cw ? d_q : s_dout;
    wire [9:0]  mra = (st == ST_WR) ? {bs, s_addr} : {bc, wp};
    always @(posedge clk) if (mw) mem[mwa] <= mwd;
    always @(posedge clk) mq <= mem[mra];
    assign s_din = mq;

    // ---- identify, by word
    reg  [15:0] idw = 16'd0;
    wire [31:0] cap = sz[xu];
    wire [15:0] chs_lo, chs_hi;
    always @(posedge clk) case (wp)
        8'd0:  idw <= 16'h0040;                 // fixed disc
        8'd1, 8'd54: idw <= cyls[xu];
        8'd3:  idw <= 16'd16;
        8'd55: idw <= {11'd0, heads[xu]};
        8'd4:  idw <= 16'd32256;                // unformatted bytes per track
        8'd5:  idw <= 16'd512;
        8'd6:  idw <= {8'd0, MSPT};
        8'd56: idw <= {8'd0, spt[xu]};
        8'd10: idw <= "TR"; 8'd11: idw <= "X6"; 8'd12: idw <= "4 "; 8'd13: idw <= {"0", xu ? "2" : "1"};     // serial number
        8'd14, 8'd15, 8'd16, 8'd17, 8'd18, 8'd19: idw <= "  ";
        8'd21: idw <= 16'd4;                    // buffer: 4 sectors
        8'd23: idw <= "1."; 8'd24: idw <= "0 "; 8'd25, 8'd26: idw <= "  ";                                   // firmware
        8'd27: idw <= "Ar"; 8'd28: idw <= "ch"; 8'd29: idw <= "im"; 8'd30: idw <= "ed"; 8'd31: idw <= "es"; 8'd32: idw <= " d"; 8'd33: idw <= "is"; 8'd34: idw <= "c ";
        8'd35, 8'd36, 8'd37, 8'd38, 8'd39, 8'd40, 8'd41, 8'd42, 8'd43, 8'd44, 8'd45, 8'd46: idw <= "  ";
        8'd53: idw <= 16'd1;
        8'd57, 8'd60: idw <= cap[15:0];
        8'd58, 8'd61: idw <= cap[31:16];
        default: idw <= 16'd0;
    endcase

    always @(posedge clk) begin
        if (!pr[u]) dout <= 16'd0;
        else case (a)
            3'd0: dout <= !drq ? 16'd0 : (st == ST_ID) ? idw : mq;
            3'd1: dout <= {8'd0, err};
            3'd2: dout <= {8'd0, cnt};
            3'd3: dout <= {8'd0, sec};
            3'd4: dout <= {8'd0, cyl[7:0]};
            3'd5: dout <= {8'd0, cyl[15:8]};
            3'd6: dout <= {8'd0, dh};
            default: dout <= {8'd0, status};
        endcase
    end

    wire s_end = ack_q & ~s_ack & own;          // a sector of ours went through
    wire last_w = dat && wp == 8'hFF;
    wire c_take = last_w && st == ST_RD, c_give = last_w && st == ST_WR;
    wire m_give = s_end && st == ST_RD, m_take = s_end && st == ST_WR;
    always @(posedge clk) begin
        // ---- images
        mt0 <= m_tgl; mt1 <= mt0; mt2 <= mt1;
        mnt <= mnt | (mt2 ^ mt1);
        if (dv_on) begin
            if (dv >= 32'd1008 && cyls[dv_u] != 16'hFFFF) begin dv <= dv - 32'd1008; cyls[dv_u] <= cyls[dv_u] + 16'd1; end
            else dv_on <= 1'b0;
        end else if (mnt != 2'd0 && st == ST_IDLE) begin
            dv_u <= ~mnt[0]; dv_on <= 1'b1; mnt <= (mnt & (mnt - 2'd1)) | (mt2 ^ mt1);
            pr[~mnt[0]] <= present[~mnt[0]];
            sz[~mnt[0]] <= mnt[0] ? size0 : size1; dv <= mnt[0] ? size0 : size1;
            cyls[~mnt[0]] <= 16'd0; heads[~mnt[0]] <= 5'd16; spt[~mnt[0]] <= MSPT;
        end

        // ---- the CPU's accesses
        sel_q <= sel;
        if (sel) begin we_q <= we; a_q <= a; d_q <= din; end
        if (dat) wp <= wp + 8'd1;
        full <= full + ((m_give | c_give) ? 3'd1 : 3'd0) - ((m_take | c_take) ? 3'd1 : 3'd0);
        if (c_take | c_give) begin
            bc <= bc + 2'd1; left_c <= left_c - 9'd1;
            if (left_c != 9'd1) begin           // the task file names the sector in hand
                cnt <= cnt - 8'd1;
                if (sec != spt[xu]) sec <= sec + 8'd1;
                else begin
                    sec <= 8'd1;
                    if ({1'b0, dh[3:0]} + 5'd1 != heads[xu]) dh[3:0] <= dh[3:0] + 4'd1;
                    else begin dh[3:0] <= 4'd0; cyl <= cyl + 16'd1; end
                end
            end else cnt <= 8'd0;
        end

        // ---- the medium
        ack_q <= s_ack;
        if (s_ack && !ack_q && (s_rd | s_wr)) begin s_rd <= 1'b0; s_wr <= 1'b0; own <= 1'b1; end
        if (s_end) begin own <= 1'b0; bs <= bs + 2'd1; lba <= lba + 32'd1; end
        if (!s_ack && !ack_q && !s_rd && !s_wr && !own && left_s != 9'd0) begin
            if ((st == ST_RD && full != 3'd4) || (st == ST_WR && full != 3'd0)) begin
                s_unit <= xu; s_lba <= lba; left_s <= left_s - 9'd1;
                if (st == ST_RD) s_rd <= 1'b1; else s_wr <= 1'b1;
            end
        end

        case (st)
            ST_MUL1: begin trk <= cyl * heads[xu] + dh[3:0]; st <= ST_MUL2; end
            ST_MUL2: begin lba <= trk * spt[xu] + sec - 32'd1; st <= ST_CHK; end
            ST_CHK: begin
                if (sec == 8'd0 || sec > spt[xu] || {1'b0, dh[3:0]} >= heads[xu] || lba + left_c > sz[xu]) begin err <= 8'h10; e_flag <= 1'b1; st <= ST_IDLE; left_c <= 9'd0; end
                else if (cmd[7:4] == 4'h2) begin st <= ST_RD; left_s <= left_c; end
                else if (cmd[7:4] == 4'h3) begin st <= ST_WR; left_s <= left_c; end
                else begin st <= ST_IDLE; left_c <= 9'd0; end
            end
            ST_RD: if (left_c == 9'd0) st <= ST_IDLE;
            ST_WR: if (left_c == 9'd0 && full == 3'd0 && !c_give) st <= ST_IDLE;
            ST_ID, ST_FMT: if (last_w) st <= ST_IDLE;
            default: ;
        endcase

        if (fin && we_q) case (a_q)
            3'd2: if (!bsy && !drq) cnt <= d_q[7:0];
            3'd3: if (!bsy && !drq) sec <= d_q[7:0];
            3'd4: if (!bsy && !drq) cyl[7:0] <= d_q[7:0];
            3'd5: if (!bsy && !drq) cyl[15:8] <= d_q[7:0];
            3'd6: if (!bsy && !drq) dh <= d_q[7:0];
            3'd7: if (st == ST_IDLE && !bsy && pr[u]) begin
                cmd <= d_q[7:0]; xu <= u; err <= 8'd0; e_flag <= 1'b0; wp <= 8'd0; full <= 3'd0; bc <= 2'd0; bs <= 2'd0; left_s <= 9'd0;
                left_c <= {cnt == 8'd0, cnt};
                casez (d_q[7:0])
                    8'h1?, 8'b1110_00??, 8'hE5, 8'hE6: begin left_c <= 9'd0; if (d_q[7:0] == 8'hE5) cnt <= 8'hFF; if (d_q[7:4] == 4'h1) cyl <= 16'd0; end
                    8'h2?, 8'h3?, 8'h4?: if (d_q[3:1] == 3'd0) st <= ST_MUL1; else begin err <= 8'h04; e_flag <= 1'b1; left_c <= 9'd0; end
                    8'h7?: left_c <= 9'd0;
                    8'h50: begin left_c <= 9'd0; st <= ST_FMT; end
                    8'h90: begin left_c <= 9'd0; err <= 8'd1; end
                    8'h91: begin left_c <= 9'd0; heads[u] <= {1'b0, dh[3:0]} + 5'd1; if (cnt != 8'd0) spt[u] <= cnt; end
                    8'hEC: begin left_c <= 9'd0; st <= ST_ID; end
                    default: begin left_c <= 9'd0; err <= 8'h04; e_flag <= 1'b1; end
                endcase
            end
            default: ;
        endcase

        if (rst) begin
            st <= ST_IDLE; cnt <= 8'd1; sec <= 8'd1; cyl <= 16'd0; dh <= 8'd0; err <= 8'd1; e_flag <= 1'b0; left_c <= 9'd0; left_s <= 9'd0; full <= 3'd0;
            s_rd <= 1'b0; s_wr <= 1'b0; own <= 1'b0; sel_q <= 1'b0;
        end
    end
endmodule
