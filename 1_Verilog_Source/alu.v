`timescale 1ns/1ps
// alu.v
// 8 bit ALU for the hex calculator. It is fully combinational, no clock.
// Add/sub is just a 9 bit add so I get the carry for free, and a case
// statement picks which operation goes to the output.
//
// op codes I used:
//   0 : y = a + b    sets Z N C V   (C is the carry out)
//   1 : y = a - b    sets Z N C V   (C is the borrow, so C=1 means a < b)
//   2 : y = a & b    sets Z N
//   3 : y = a | b    sets Z N
//   4 : y = b        sets Z N       just passes b through (LDA, TBA, POP)
//   5 : y = -a       sets Z N       2's complement, for NEG
module alu (
    input      [7:0] a,        // always the accumulator
    input      [7:0] b,        // memory operand, B reg or stack data
    input      [2:0] op,
    output reg [7:0] y,
    output           z,        // zero
    output           n,        // negative, just the MSB of y
    output reg       c,        // carry for add, borrow for sub
    output reg       v         // signed overflow
);
    reg [8:0] t;               // one extra bit to catch the carry/borrow

    always @(*) begin
        // give everything a default value, otherwise we get latches
        t = 9'd0;
        c = 1'b0;
        v = 1'b0;
        case (op)
            3'd0: begin                             // add
                t = {1'b0, a} + {1'b0, b};
                y = t[7:0];
                c = t[8];
                // overflow if both inputs had same sign but answer sign is different
                v = (a[7] == b[7]) && (y[7] != a[7]);
            end
            3'd1: begin                             // subtract
                t = {1'b0, a} - {1'b0, b};
                y = t[7:0];
                c = t[8];                           // 1 here means we borrowed
                v = (a[7] != b[7]) && (y[7] != a[7]);
            end
            3'd2:    y = a & b;
            3'd3:    y = a | b;
            3'd4:    y = b;
            3'd5: begin                             // neg, done as 0 - a
                t = 9'd0 - {1'b0, a};
                y = t[7:0];
            end
            default: y = 8'h00;
        endcase
    end

    assign z = (y == 8'h00);
    assign n = y[7];
endmodule
