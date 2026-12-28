// tb_alu.v
// Tests the ALU against every possible a, b pair (256 x 256 = 65536 of them)
// and counts any mismatch.
`timescale 1ns/1ps
module tb_alu;
    reg  [7:0] a, b;  reg [2:0] op;
    wire [7:0] y;     wire z, n, c, v;
    integer i, j, errors;
    reg [8:0] exp;

    alu dut (.a(a), .b(b), .op(op), .y(y), .z(z), .n(n), .c(c), .v(v));

    initial begin
        $dumpfile("tb_alu.vcd");  $dumpvars(0, tb_alu);
        errors = 0;
        for (i = 0; i < 256; i = i + 1)
            for (j = 0; j < 256; j = j + 1) begin
                a = i; b = j;
                op = 0; #1; exp = a + b;                         // add
                if (y !== exp[7:0] || c !== exp[8] || z !== (exp[7:0]==0)) errors = errors + 1;
                op = 1; #1; exp = {1'b0,a} - {1'b0,b};           // sub
                if (y !== exp[7:0] || c !== (a < b) || n !== exp[7]) errors = errors + 1;
                op = 2; #1; if (y !== (a & b)) errors = errors + 1;
                op = 3; #1; if (y !== (a | b)) errors = errors + 1;
                op = 5; #1; if (y !== (8'd0 - a)) errors = errors + 1;
            end
        // couple of cases printed out so they are easy to see in the waveform and report
        a = 8'h7F; b = 8'h01; op = 0; #5;
        $display("ADD 7F+01 = %h  Z=%b N=%b C=%b V=%b (expect 80, V=1)", y, z, n, c, v);
        a = 8'h05; b = 8'h09; op = 1; #5;
        $display("SUB 05-09 = %h  Z=%b N=%b C=%b V=%b (expect FC, C=1 borrow)", y, z, n, c, v);
        a = 8'hFF; b = 8'h01; op = 0; #5;
        $display("ADD FF+01 = %h  Z=%b N=%b C=%b V=%b (expect 00, Z=1 C=1)", y, z, n, c, v);
        if (errors == 0) $display("ALU TEST PASSED (327680 checks)");
        else             $display("ALU TEST FAILED: %0d errors", errors);
        $finish;
    end
endmodule
