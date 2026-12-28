// tb_keypad.v
// Checks the keypad scanner on its own. Every key is pressed once with some
// contact bounce added, and at the end a very short glitch is sent which
// should be ignored.
`timescale 1ns/1ps
module tb_keypad;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;                     // 100 MHz clock, only for sim

    // scan tick every 4 clocks to keep it quick
    wire tick;
    tick_gen #(.DIV(4)) u_tick (.clk(clk), .rst(rst), .tick(tick));

    wire [4:0] row_n;  wire key_valid;  wire [4:0] key_code;
    reg        pressed;  reg [2:0] prow;  reg [1:0] pcol;

    // simple keypad model: when a key is down its row and column get shorted
    wire [3:0] col_n;
    assign col_n[0] = !(pressed && pcol == 0 && row_n[prow] == 1'b0);
    assign col_n[1] = !(pressed && pcol == 1 && row_n[prow] == 1'b0);
    assign col_n[2] = !(pressed && pcol == 2 && row_n[prow] == 1'b0);
    assign col_n[3] = !(pressed && pcol == 3 && row_n[prow] == 1'b0);

    keypad_scanner #(.DEBOUNCE(3)) dut (.clk(clk), .rst(rst), .scan_tick(tick),
        .col_n(col_n), .row_n(row_n), .key_valid(key_valid), .key_code(key_code));

    integer k, errors, got, count;
    reg [4:0] last;
    always @(posedge clk) if (key_valid) begin count = count + 1; last = key_code; end

    task press(input [4:0] code);
        integer b;
        begin
            prow = code[4:2];  pcol = code[1:0];
            for (b = 0; b < 3; b = b + 1) begin     // bounce while pressing
                pressed = 1; #30; pressed = 0; #20;
            end
            pressed = 1; #1500;                      // key held down
            for (b = 0; b < 3; b = b + 1) begin     // bounce while releasing
                pressed = 0; #20; pressed = 1; #20;
            end
            pressed = 0; #800;
        end
    endtask

    initial begin
        $dumpfile("tb_keypad.vcd");  $dumpvars(0, tb_keypad);
        pressed = 0; prow = 0; pcol = 0; errors = 0; count = 0;
        #50 rst = 0;
        for (k = 0; k < 20; k = k + 1) begin
            got = count;
            press(k);
            if (count != got + 1 || last != k) begin
                errors = errors + 1;
                $display("key %h : FAIL (events=%0d code=%h)", k, count - got, last);
            end else
                $display("key %h : code %h  OK", k, last);
        end
        // a 20 ns glitch, this should not be taken as a key press
        got = count; prow = 1; pcol = 1; pressed = 1; #20; pressed = 0; #1000;
        if (count != got) begin errors = errors + 1; $display("glitch accepted: FAIL"); end
        else $display("short glitch rejected  OK");
        if (errors == 0) $display("KEYPAD TEST PASSED"); else $display("KEYPAD TEST FAILED (%0d)", errors);
        $finish;
    end
endmodule
