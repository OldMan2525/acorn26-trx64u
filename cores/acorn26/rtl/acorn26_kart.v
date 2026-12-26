// SPDX-License-Identifier: GPL-3.0-or-later
// S4 (D28): the Archimedes keyboard controller: the other end of IOC's KART. Protocol: Acorn A500/R200 service manual, "The keyboard and mouse", with the
// tolerances of MiSTer's support/archie/archie.cpp (an unasked acknowledge only sets the modes). Written for this project.
//
// Sources, each event a row/column pair {row[2:0], col[3:0]} = the code archie.cpp's table uses:
//   - the C64 keyboard (keys[col * 8 + row], 1 = down), mapped by what is PRINTED on the C64's keycap (function m64 below); C= is a layer for the keys the
//     C64 has not got. A symbol that needs the other SHIFT state on the Archimedes gets a SHIFT event around it.
//   - the USB keyboard: the app's raw key events {release, code} (coreapp rawkeys.cc) through a 16 entry FIFO; rk_room says that 8 more fit. Code 7F = a GUI
//     key (WIN / CMD): never sent; while it is down new presses are dropped, so the menu's hotkeys (WIN + F12) do not reach RISC OS.
//   - the USB mouse: signed deltas (HID: y down) and buttons b0 left, b1 right, b2 middle -> Select 70, Adjust 72, Menu 71.
// Keys are sent only while the ARM enabled scanning (SACK / SMAK); C64 keys held across a reset are sent then (DELETE / R / T at power-on), as the real one does.
// hold: the machine is frozen (menu): nothing is sent and no time-out runs. A C64 key pressed for the menu and still down when it closes is not sent.
`timescale 1ns / 1ps
module acorn26_kart #(
    parameter integer CLK_HZ = 42000000,
    parameter integer GAP_US = 400,             // from the last byte either way to the next byte to the ARM: about one 10 bit frame at 31250 baud
    parameter integer HRST_MS = 20,             // a reset step without an answer: HRST again
    parameter integer ACK_MS = 100,             // no acknowledge: protocol error, HRST
    parameter integer KTICK = 14                // the C64 matrix is sampled every 2^KTICK clocks (0.4 ms)
) (
    input  wire        clk,                     // clk_sys
    input  wire        rst,                     // the machine's reset
    input  wire        hold,
    input  wire [7:0]  arm_data,                // IOC kbd_out: a byte from the ARM at the rising edge of the strobe
    input  wire        arm_stb,
    output reg  [7:0]  kbd_data = 8'd0,         // IOC kbd_in: a byte to the ARM, one clock of strobe
    output reg         kbd_stb = 1'b0,
    input  wire [63:0] keys,                    // any clock
    input  wire        cpu_clk,                 // the app's side
    input  wire        rk_we,
    input  wire [7:0]  rk_wdata,
    output wire        rk_room,
    input  wire [7:0]  m_dx,                    // quasi static; the toggle says a new pair is there
    input  wire [7:0]  m_dy,
    input  wire        m_tgl,
    input  wire [2:0]  m_btn,
    output wire [7:0]  stat                     // {LEDs[2:0], mouse on, scan on, state[2:0]}
);
    localparam integer GAP_CLKS = CLK_HZ / 1000000 * GAP_US;
    localparam integer HRST_CLKS = CLK_HZ / 1000 * HRST_MS;
    localparam integer ACK_CLKS = CLK_HZ / 1000 * ACK_MS;
    localparam [7:0] HRST = 8'hFF, RAK1 = 8'hFE, RAK2 = 8'hFD, BACK = 8'h3F;

    // ---------------------------------------------------------------- C64 key -> {send, SHIFT forced, SHIFT value, code}
    localparam [1:0] AS = 2'b00, UP = 2'b10, SH = 2'b11;        // SHIFT as it is, forced up, forced down
    localparam [9:0] NONE = 10'd0;
    function [9:0] k(input [1:0] s, input [6:0] c); k = {1'b1, s, c}; endfunction
    function [9:0] m64(input cb, input sh, input [5:0] i);
        if (cb) case (i)                                        // the C= layer
            6'd4:  m64 = k(UP, 7'h09);  6'd5:  m64 = k(UP, 7'h0A);  // F1 F3 F5 F7 -> F9 F10 F11 F12
            6'd6:  m64 = k(UP, 7'h0B);  6'd3:  m64 = k(UP, 7'h0C);
            6'd0:  m64 = k(UP, 7'h34);                          // DEL -> Delete
            6'd51: m64 = k(UP, 7'h35);                          // HOME -> Copy (End)
            6'd7:  m64 = sh ? k(UP, 7'h21) : k(UP, 7'h36);      // CRSR down / up -> Page Down / Page Up
            6'd58: m64 = k(AS, 7'h5E);                          // CTRL -> Alt
            6'd57: m64 = k(UP, 7'h5D);                          // left arrow -> Caps Lock
            6'd63: m64 = k(AS, 7'h0F);                          // RUN/STOP -> Break
            6'd45: m64 = k(SH, 7'h31);  6'd50: m64 = k(SH, 7'h32);  // : ; -> { }
            6'd46: m64 = k(UP, 7'h10);                          // @ -> `
            6'd55: m64 = k(UP, 7'h33);                          // / -> backslash
            6'd44: m64 = k(SH, 7'h1B);                  // . -> _
            default: m64 = NONE;                                // C= + RESTORE, +, -, R, P are the menu's hotkeys
        endcase
        else case (i)
            6'd0:  m64 = sh ? k(UP, 7'h1F) : k(AS, 7'h1E);      // INST / DEL -> Insert / Backspace
            6'd1:  m64 = k(AS, 7'h47);
            6'd2:  m64 = sh ? k(UP, 7'h62) : k(AS, 7'h64);      // CRSR left / right
            6'd7:  m64 = sh ? k(UP, 7'h59) : k(AS, 7'h63);      // CRSR up / down
            6'd4:  m64 = sh ? k(UP, 7'h02) : k(AS, 7'h01);      // F1 .. F8
            6'd5:  m64 = sh ? k(UP, 7'h04) : k(AS, 7'h03);
            6'd6:  m64 = sh ? k(UP, 7'h06) : k(AS, 7'h05);
            6'd3:  m64 = sh ? k(UP, 7'h08) : k(AS, 7'h07);
            6'd56: m64 = k(AS, 7'h11);                          // 1 !
            6'd59: m64 = sh ? k(SH, 7'h46) : k(AS, 7'h12);      // 2 "
            6'd8:  m64 = k(AS, 7'h13);                          // 3 #
            6'd11: m64 = k(AS, 7'h14);                          // 4 $
            6'd16: m64 = k(AS, 7'h15);                          // 5 %
            6'd19: m64 = sh ? k(SH, 7'h17) : k(AS, 7'h16);      // 6 &
            6'd24: m64 = sh ? k(UP, 7'h46) : k(AS, 7'h17);      // 7 '
            6'd27: m64 = sh ? k(SH, 7'h19) : k(AS, 7'h18);      // 8 (
            6'd32: m64 = sh ? k(SH, 7'h1A) : k(AS, 7'h19);      // 9 )
            6'd35: m64 = k(UP, 7'h1A);                          // 0
            6'd40: m64 = k(SH, 7'h1C);                          // +
            6'd43: m64 = sh ? k(SH, 7'h33) : k(AS, 7'h1B);      // - |
            6'd48: m64 = k(UP, 7'h1D);                          // pound
            6'd49: m64 = k(SH, 7'h18);                          // *
            6'd46: m64 = k(SH, 7'h12);                          // @
            6'd54: m64 = sh ? k(SH, 7'h10) : k(SH, 7'h16);      // up arrow ^, shifted ~
            6'd45: m64 = sh ? k(UP, 7'h31) : k(SH, 7'h45);      // : [
            6'd50: m64 = sh ? k(UP, 7'h32) : k(AS, 7'h45);      // ; ]
            6'd53: m64 = k(UP, 7'h1C);                          // =
            6'd47: m64 = k(AS, 7'h55);  6'd44: m64 = k(AS, 7'h56);  6'd55: m64 = k(AS, 7'h57);     // , < . > / ?
            6'd51: m64 = sh ? k(UP, 7'h35) : k(AS, 7'h20);      // HOME -> Home, CLR -> Copy (End)
            6'd57: m64 = k(AS, 7'h26);                          // left arrow -> Tab
            6'd58: m64 = k(AS, 7'h3B);                          // CTRL
            6'd60: m64 = k(AS, 7'h5F);                          // SPACE
            6'd63: m64 = k(AS, 7'h00);                          // RUN/STOP -> Esc
            6'd62: m64 = k(AS, 7'h27);  6'd9:  m64 = k(AS, 7'h28);  6'd14: m64 = k(AS, 7'h29);     // Q W E R T Y U I O P
            6'd17: m64 = k(AS, 7'h2A);  6'd22: m64 = k(AS, 7'h2B);  6'd25: m64 = k(AS, 7'h2C);
            6'd30: m64 = k(AS, 7'h2D);  6'd33: m64 = k(AS, 7'h2E);  6'd38: m64 = k(AS, 7'h2F);
            6'd41: m64 = k(AS, 7'h30);
            6'd10: m64 = k(AS, 7'h3C);  6'd13: m64 = k(AS, 7'h3D);  6'd18: m64 = k(AS, 7'h3E);     // A S D F G H J K L
            6'd21: m64 = k(AS, 7'h3F);  6'd26: m64 = k(AS, 7'h40);  6'd29: m64 = k(AS, 7'h41);
            6'd34: m64 = k(AS, 7'h42);  6'd37: m64 = k(AS, 7'h43);  6'd42: m64 = k(AS, 7'h44);
            6'd12: m64 = k(AS, 7'h4E);  6'd23: m64 = k(AS, 7'h4F);  6'd20: m64 = k(AS, 7'h50);     // Z X C V B N M
            6'd31: m64 = k(AS, 7'h51);  6'd28: m64 = k(AS, 7'h52);  6'd39: m64 = k(AS, 7'h53);
            6'd36: m64 = k(AS, 7'h54);
            default: m64 = NONE;                                // the two SHIFTs and C= are no keys of their own
        endcase
    endfunction

    // ---------------------------------------------------------------- the USB key FIFO: written in cpu_clk, read in clk, Gray pointers
    (* ram_style = "distributed" *) reg [7:0] fq [0:15];
    reg  [4:0] wp = 5'd0, wg = 5'd0, rp = 5'd0, rg = 5'd0;
    (* ASYNC_REG = "TRUE" *) reg [4:0] rg1 = 5'd0, rg2 = 5'd0;
    (* ASYNC_REG = "TRUE" *) reg [4:0] wg1 = 5'd0, wg2 = 5'd0;
    wire [4:0] rb = {rg2[4], ^rg2[4:3], ^rg2[4:2], ^rg2[4:1], ^rg2[4:0]};
    wire [4:0] fill = wp - rb;
    wire       f_we = rk_we & ~fill[4];
    wire [4:0] wp_n = wp + 5'd1, rp_n = rp + 5'd1;
    assign rk_room = fill <= 5'd8;
    always @(posedge cpu_clk) if (f_we) fq[wp[3:0]] <= rk_wdata;
    always @(posedge cpu_clk) begin
        rg1 <= rg; rg2 <= rg1;
        if (f_we) begin wp <= wp_n; wg <= wp_n ^ (wp_n >> 1); end
    end
    wire       f_ne = rg != wg2;
    wire [7:0] f_q = fq[rp[3:0]];

    // ---------------------------------------------------------------- the C64 matrix and the mouse in clk
    (* ASYNC_REG = "TRUE" *) reg [63:0] ks1 = 64'd0;
    reg  [63:0] ks = 64'd0;
    reg  [KTICK-1:0] ktick = 0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] mt = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] mb1 = 3'd0, mb = 3'd0;
    reg  signed [10:0] ax = 11'sd0, ay = 11'sd0;               // motion not sent yet, y up
    function signed [10:0] sat(input signed [11:0] v);
        sat = (v > 12'sd1000) ? 11'sd1000 : (v < -12'sd1000) ? -11'sd1000 : v[10:0];
    endfunction
    function signed [6:0] clip(input signed [10:0] v);
        clip = (v > 11'sd63) ? 7'sd63 : (v < -11'sd63) ? -7'sd63 : v[6:0];
    endfunction
    wire signed [6:0] sx = clip(ax), sy = clip(ay);
    wire       m_new = mt[2] ^ mt[1];

    // ---------------------------------------------------------------- the protocol
    localparam [2:0] S_HRST = 3'd0, S_RAK1 = 3'd1, S_RAK2 = 3'd2, S_IDLE = 3'd3, S_ACK1 = 3'd4, S_ACK2 = 3'd5;
    reg  [2:0]  st = S_HRST;
    reg  [22:0] tmo = 23'd0;
    reg  [15:0] gap = 16'd0;
    reg         tx = 1'b0;                      // tx_b waits for the gap
    reg  [7:0]  tx_b = 8'd0, b2 = 8'd0;
    reg         astb_q = 1'b0, rx = 1'b0;
    reg  [7:0]  rx_b = 8'd0;
    reg         scan_on = 1'b0, mouse_on = 1'b0, id_req = 1'b0, pd_req = 1'b0, m_req = 1'b0;
    reg  [3:0]  pd = 4'd0;
    reg  [2:0]  leds = 3'd0;
    reg  [63:0] kdown = 64'd0;                  // C64 keys the ARM (or nobody: no code) was told
    (* ram_style = "distributed" *) reg [7:0] kcode [0:63];     // {sent, code} of the press, for its release
    reg  [5:0]  ki = 6'd0;
    reg         sh_sent = 1'b0, frc = 1'b0, frc_v = 1'b0;
    reg  [5:0]  frc_i = 6'd0;
    reg  [2:0]  mb_sent = 3'd0;
    reg         gui = 1'b0;
    assign stat = {leds, mouse_on, scan_on, st};

    wire       go = ~rst & ~hold & ~rx & ~tx;
    wire       cb = ks[61];
    wire       sh = ks[15] | ks[52];
    wire       want_sh = frc ? frc_v : sh;
    wire [9:0] m = m64(cb, sh, ki);
    wire       kdiff = (ks[ki] != kdown[ki]) && ki != 6'd15 && ki != 6'd52 && ki != 6'd61;
    wire       kpress = kdiff & ks[ki];
    wire       kneed = kpress & m[9] & (sh_sent != (m[8] ? m[7] : sh));       // the key needs the other SHIFT state first
    wire [7:0] kold = kcode[ki];
    wire       kc_we = go & (st == S_IDLE) & scan_on & ~(id_req | pd_req) & (want_sh == sh_sent) & kpress & ~kneed;
    wire       kc_menu = ~rst & hold & kpress;                    // pressed while the menu is open: taken as down, never sent
    wire       kc_w = kc_we | kc_menu;
    wire [7:0] kc_d = {m[9] & ~kc_menu, m[6:0]};
    always @(posedge clk) if (kc_w) kcode[ki] <= kc_d;

    task send(input [7:0] b); begin tx <= 1'b1; tx_b <= b; end endtask
    task event2(input up, input [6:0] c); begin                 // KDDA C0 / KUDA D0 with the row, then the column
        send({3'b110, up, 1'b0, c[6:4]}); b2 <= {3'b110, up, c[3:0]}; st <= S_ACK1; tmo <= 23'd0;
    end endtask

    always @(posedge clk) begin
        ks1 <= keys; ktick <= ktick + 1'b1;
        if (&ktick) ks <= ks1;
        mt <= {mt[1:0], m_tgl}; mb1 <= m_btn; mb <= mb1;
        wg1 <= wg; wg2 <= wg1;
        astb_q <= arm_stb;
        kbd_stb <= 1'b0;
        if (gap != 16'd0) gap <= gap - 16'd1;
        if (m_new) begin ax <= sat(ax + $signed(m_dx)); ay <= sat(ay - $signed(m_dy)); end
        if (~hold) tmo <= tmo + 23'd1;
        if (hold) begin ki <= ki + 6'd1; if (kc_menu) kdown[ki] <= 1'b1; end

        if (rx & ~hold) begin
            rx <= 1'b0;
            casez (rx_b)
                HRST: begin
                    scan_on <= 1'b0; mouse_on <= 1'b0; id_req <= 1'b0; pd_req <= 1'b0; m_req <= 1'b0;
                    kdown <= 64'd0; sh_sent <= 1'b0; frc <= 1'b0; mb_sent <= 3'd0; ax <= 11'sd0; ay <= 11'sd0;
                    send(HRST); st <= S_RAK1; tmo <= 23'd0;
                end
                RAK1: if (st == S_RAK1) begin send(RAK1); st <= S_RAK2; tmo <= 23'd0; end
                      else begin tx <= 1'b0; st <= S_HRST; end
                RAK2: if (st == S_RAK2) begin send(RAK2); st <= S_IDLE; end
                      else begin tx <= 1'b0; st <= S_HRST; end
                8'h20: id_req <= 1'b1;
                8'h22: m_req <= 1'b1;
                8'h4?: begin pd_req <= 1'b1; pd <= rx_b[3:0]; end
                8'b00000???: leds <= rx_b[2:0];
                BACK: if (st == S_ACK1 && !tx) begin send(b2); st <= S_ACK2; tmo <= 23'd0; end
                      else begin tx <= 1'b0; st <= S_HRST; end
                8'b001100??: begin                              // NACK, SACK, MACK, SMAK
                    scan_on <= rx_b[0]; mouse_on <= rx_b[1];
                    if ((st == S_ACK1 || st == S_ACK2) && !tx) st <= S_IDLE;     // a byte not sent yet stays
                end
                default: ;                                      // PRST and unknown codes
            endcase
        end else if (tx & ~hold) begin
            tmo <= 23'd0;
            if (gap == 16'd0) begin kbd_data <= tx_b; kbd_stb <= 1'b1; tx <= 1'b0; gap <= GAP_CLKS; end
        end else if (go) case (st)
            S_HRST: begin send(HRST); st <= S_RAK1; tmo <= 23'd0; end
            S_RAK1, S_RAK2: if (tmo >= HRST_CLKS) st <= S_HRST;
            S_ACK1, S_ACK2: if (tmo >= ACK_CLKS) st <= S_HRST;
            default: begin
                if (id_req) begin id_req <= 1'b0; send(8'h81); end                 // KBID 1: the standard (UK) keyboard
                else if (pd_req) begin pd_req <= 1'b0; send({4'hE, pd}); end
                else if (scan_on && want_sh != sh_sent) begin sh_sent <= want_sh; event2(~want_sh, 7'h4C); end
                else if (scan_on && kdiff) begin
                    if (kneed) begin frc <= m[8]; frc_v <= m[7]; frc_i <= ki; end
                    else begin
                        kdown[ki] <= ks[ki];
                        if (ks[ki]) begin
                            if (m[9]) event2(1'b0, m[6:0]);
                            if (m[9]) begin frc <= m[8]; frc_v <= m[7]; frc_i <= ki; end     // its SHIFT state holds until it is up or the next key (auto-repeat)
                        end else begin
                            if (kold[7]) event2(1'b1, kold[6:0]);
                            if (frc_i == ki) frc <= 1'b0;
                        end
                        ki <= ki + 6'd1;
                    end
                end
                else if (frc && !ks[frc_i] && !kdown[frc_i]) frc <= 1'b0;           // gone before it was sent
                else if (scan_on && mb != mb_sent) begin
                    if (mb[0] != mb_sent[0])      begin mb_sent[0] <= mb[0]; event2(~mb[0], 7'h70); end
                    else if (mb[1] != mb_sent[1]) begin mb_sent[1] <= mb[1]; event2(~mb[1], 7'h72); end
                    else                          begin mb_sent[2] <= mb[2]; event2(~mb[2], 7'h71); end
                end
                else if (scan_on && f_ne) begin
                    rp <= rp_n; rg <= rp_n ^ (rp_n >> 1);
                    if (f_q[6:0] == 7'h7F) gui <= ~f_q[7];
                    else if (f_q[7] | ~gui) event2(f_q[7], f_q[6:0]);
                    ki <= ki + 6'd1;
                end
                else if (m_req || (mouse_on && (ax != 0 || ay != 0))) begin
                    m_req <= 1'b0;
                    send({1'b0, sx}); b2 <= {1'b0, sy}; st <= S_ACK1; tmo <= 23'd0;
                    ax <= m_new ? sat(ax - sx + $signed(m_dx)) : ax - sx;
                    ay <= m_new ? sat(ay - sy - $signed(m_dy)) : ay - sy;
                    ki <= ki + 6'd1;
                end
                else ki <= ki + 6'd1;
            end
        endcase

        if (arm_stb & ~astb_q) begin rx <= 1'b1; rx_b <= arm_data; gap <= GAP_CLKS; end
        if (rst) begin
            st <= S_HRST; tx <= 1'b0; rx <= 1'b0; scan_on <= 1'b0; mouse_on <= 1'b0; id_req <= 1'b0; pd_req <= 1'b0; m_req <= 1'b0;
            kdown <= 64'd0; sh_sent <= 1'b0; frc <= 1'b0; mb_sent <= 3'd0; ax <= 11'sd0; ay <= 11'sd0; leds <= 3'd0; gui <= 1'b0; tmo <= 23'd0;
        end
    end
endmodule
