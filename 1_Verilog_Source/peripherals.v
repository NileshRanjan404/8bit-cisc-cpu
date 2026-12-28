`timescale 1ns/1ps
// peripherals.v
// Everything around the CPU: clock divider, reset synchroniser, keypad
// scanner, 7 segment decoder, display driver and the I/O port registers.


// tick_gen
// Divides the clock down. Output is a pulse one clock wide every DIV clocks
// (just a mod DIV counter). I use three of these: keypad scan, display
// refresh and the timer interrupt.
module tick_gen #(parameter DIV = 1000) (
    input  clk, rst,
    output tick
);
    reg [19:0] cnt;
    always @(posedge clk)
        if (rst || cnt == DIV - 1) cnt <= 20'd0;
        else                       cnt <= cnt + 20'd1;
    assign tick = (cnt == DIV - 1);
endmodule


// reset_sync
// Takes the active low reset button and gives a clean active high reset
// that is synchronous to clk. Reset goes on straight away when the button
// is pressed, and comes off two clocks after it is released.
module reset_sync (
    input  clk,
    input  rst_n,           // comes from the RC + button + Schmitt trigger
    output rst
);
    reg [1:0] s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) s <= 2'b11;
        else        s <= {s[0], 1'b0};
    assign rst = s[1];
endmodule


// keypad_scanner
// For the 5 row x 4 column keypad. Rows are pulled low one at a time and
// the columns have pull ups, so a column reads 0 only if a key on the
// current row is pressed. Key code = row*4 + col.
//
//            col0 col1 col2 col3
//     row0    0    1    2    3
//     row1    4    5    6    7
//     row2    8    9    A    B
//     row3    C    D    E    F
//     row4    +    -    x    =        (these give 10h, 11h, 12h, 13h)
//
// The FSM is SCAN, then DEBOUNCE, then RELEASE, then back to SCAN.
// A key only counts if it stays the same for DEBOUNCE scan ticks.
module keypad_scanner #(parameter DEBOUNCE = 4) (
    input            clk, rst,
    input            scan_tick,     // slow enable, around 1 kHz on hardware
    input      [3:0] col_n,         // active low
    output reg [4:0] row_n,         // active low
    output reg       key_valid,     // goes high for one clock when a key is accepted
    output reg [4:0] key_code
);
    localparam S_SCAN = 2'd0, S_DEB = 2'd1, S_REL = 2'd2;

    reg [1:0] state;
    reg [2:0] r;                    // which row we are driving right now
    reg [3:0] colsave;              // column pattern when the key was first seen
    reg [3:0] cnt;                  // debounce count
    reg [1:0] c;                    // column number after encoding

    // row decoder, 3 to 5 with active low outputs
    always @(*)
        case (r)
            3'd0:    row_n = 5'b11110;
            3'd1:    row_n = 5'b11101;
            3'd2:    row_n = 5'b11011;
            3'd3:    row_n = 5'b10111;
            3'd4:    row_n = 5'b01111;
            default: row_n = 5'b11111;
        endcase

    // priority encoder for the columns
    always @(*)
        if      (!col_n[0]) c = 2'd0;
        else if (!col_n[1]) c = 2'd1;
        else if (!col_n[2]) c = 2'd2;
        else                c = 2'd3;

    always @(posedge clk) begin
        if (rst) begin
            state <= S_SCAN;  r <= 3'd0;  colsave <= 4'hF;  cnt <= 4'd0;
            key_valid <= 1'b0;  key_code <= 5'd0;
        end else begin
            key_valid <= 1'b0;
            if (scan_tick)
                case (state)
                    S_SCAN:
                        if (col_n != 4'hF) begin        // some key on row r is down
                            colsave <= col_n;  cnt <= 4'd0;  state <= S_DEB;
                        end else
                            r <= (r == 3'd4) ? 3'd0 : r + 3'd1;   // nothing here, try next row
                    S_DEB:
                        if (col_n == colsave) begin
                            if (cnt == DEBOUNCE - 1) begin   // held steady long enough
                                key_valid <= 1'b1;
                                key_code  <= {r, c};          // same as r*4 + c
                                cnt   <= 4'd0;
                                state <= S_REL;
                            end else
                                cnt <= cnt + 4'd1;
                        end else
                            state <= S_SCAN;                  // changed, so it was just bounce
                    S_REL:                                    // wait till the key is properly let go
                        if (col_n == 4'hF) begin
                            if (cnt == DEBOUNCE - 1) begin cnt <= 4'd0; state <= S_SCAN; end
                            else cnt <= cnt + 4'd1;
                        end else
                            cnt <= 4'd0;
                    default: state <= S_SCAN;
                endcase
        end
    end
endmodule


// sevenseg
// Hex digit to segments. Display is common cathode so 1 turns a segment on.
// seg = {g, f, e, d, c, b, a}
module sevenseg (
    input      [3:0] hex,
    output reg [6:0] seg
);
    always @(*)
        case (hex)          //  gfedcba
            4'h0: seg = 7'b0111111;
            4'h1: seg = 7'b0000110;
            4'h2: seg = 7'b1011011;
            4'h3: seg = 7'b1001111;
            4'h4: seg = 7'b1100110;
            4'h5: seg = 7'b1101101;
            4'h6: seg = 7'b1111101;
            4'h7: seg = 7'b0000111;
            4'h8: seg = 7'b1111111;
            4'h9: seg = 7'b1101111;
            4'hA: seg = 7'b1110111;
            4'hB: seg = 7'b1111100;   // lowercase b, otherwise it looks like 8
            4'hC: seg = 7'b0111001;
            4'hD: seg = 7'b1011110;   // lowercase d, otherwise it looks like 0
            4'hE: seg = 7'b1111001;
            4'hF: seg = 7'b1110001;
        endcase
endmodule


// display_driver
// Multiplexes the 4 common cathode digits, one at a time.
// dig_n[i] = 0 turns on digit i (pulls its cathode low).
// If neg is 1 the leftmost digit (digit 3) shows a minus sign instead,
// that's how negative answers from SUB are shown.
module display_driver (
    input            clk, rst,
    input            refresh_tick,   // 1 kHz means 250 Hz per digit, no visible flicker
    input     [15:0] value,          // {DISP_HI, DISP_LO}
    input            neg,            // bit 0 of DISP_CTRL
    output     [6:0] seg,            // segment lines, shared by all digits
    output reg [3:0] dig_n           // active low digit enables
);
    reg  [1:0] sel;                  // 2 bit counter, which digit is on
    reg  [3:0] nib;
    wire [6:0] hexseg;

    always @(posedge clk)
        if (rst)               sel <= 2'd0;
        else if (refresh_tick) sel <= sel + 2'd1;

    always @(*) begin                // picks the nibble and enables the matching digit
        case (sel)
            2'd0: begin nib = value[3:0];   dig_n = 4'b1110; end
            2'd1: begin nib = value[7:4];   dig_n = 4'b1101; end
            2'd2: begin nib = value[11:8];  dig_n = 4'b1011; end
            default: begin nib = value[15:12]; dig_n = 4'b0111; end
        endcase
    end

    sevenseg u_dec (.hex(nib), .seg(hexseg));

    // minus sign is only segment g
    assign seg = (neg && sel == 2'd3) ? 7'b1000000 : hexseg;
endmodule


// io_ports
// The memory mapped I/O registers, selected when the address is C0x.
//   C00 KEY_DATA   read only    bits 4:0 = key code. Reading this clears KEY_READY
//   C01 KEY_STATUS read only    bit 0 = KEY_READY (same signal goes to INT0)
//   C02 DISP_LO    read/write   right two hex digits
//   C03 DISP_HI    read/write   left two hex digits
//   C04 DISP_CTRL  read/write   bit 0 = show minus sign
module io_ports (
    input            clk, rst,
    input            cs,             // high when address is in the I/O range
    input      [2:0] addr,           // A2 to A0
    input      [7:0] wdata,
    input            wr, rd,
    output reg [7:0] rdata,
    input            key_valid,      // from the keypad scanner
    input      [4:0] key_in,
    output reg       key_ready,
    output reg [7:0] disp_lo, disp_hi,
    output reg       disp_neg
);
    reg [4:0] key_code;

    always @(posedge clk) begin
        if (rst) begin
            key_ready <= 1'b0;  key_code <= 5'd0;
            disp_lo <= 8'h00;  disp_hi <= 8'h00;  disp_neg <= 1'b0;
        end else begin
            if (key_valid) begin                       // new key came in, store it
                key_code  <= key_in;
                key_ready <= 1'b1;
            end else if (cs && rd && addr == 3'd0)     // CPU has read KEY_DATA
                key_ready <= 1'b0;
            if (cs && wr)
                case (addr)
                    3'd2: disp_lo  <= wdata;
                    3'd3: disp_hi  <= wdata;
                    3'd4: disp_neg <= wdata[0];
                    default: ;
                endcase
        end
    end

    always @(*)
        case (addr)
            3'd0:    rdata = {3'b000, key_code};
            3'd1:    rdata = {7'b0, key_ready};
            3'd2:    rdata = disp_lo;
            3'd3:    rdata = disp_hi;
            3'd4:    rdata = {7'b0, disp_neg};
            default: rdata = 8'h00;
        endcase
endmodule
