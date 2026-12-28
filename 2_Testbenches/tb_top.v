// tb_top.v
// Test of the whole calculator. The testbench presses keys on a model of the
// keypad, the firmware runs (using the keypad interrupt INT0 and the timer
// interrupt INT1), and then I read the 4 digit display back from the
// multiplexed seg and dig_n pins and compare it with the expected answer.
`timescale 1ns/1ps
module tb_top;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    wire [4:0] row_n;  wire [6:0] seg;  wire [3:0] dig_n;
    reg        pressed = 0;  reg [2:0] prow = 0;  reg [1:0] pcol = 0;

    // model of the 5x4 keypad matrix
    wire [3:0] col_n;
    assign col_n[0] = !(pressed && pcol == 0 && row_n[prow] == 1'b0);
    assign col_n[1] = !(pressed && pcol == 1 && row_n[prow] == 1'b0);
    assign col_n[2] = !(pressed && pcol == 2 && row_n[prow] == 1'b0);
    assign col_n[3] = !(pressed && pcol == 3 && row_n[prow] == 1'b0);

    calc_top #(.PROG("program.hex"), .SCAN_DIV(4), .REFRESH_DIV(4),
               .TIMER_DIV(1500), .DEBOUNCE(3))
        dut (.clk(clk), .rst_n(rst_n), .col_n(col_n), .row_n(row_n), .seg(seg), .dig_n(dig_n));

    // remember what each digit was showing the last time it was turned on
    reg [6:0] shown [0:3];
    always @(posedge clk) begin
        if (!dig_n[0]) shown[0] <= seg;
        if (!dig_n[1]) shown[1] <= seg;
        if (!dig_n[2]) shown[2] <= seg;
        if (!dig_n[3]) shown[3] <= seg;
    end

    function [7:0] seg2chr(input [6:0] s);     // segment pattern back to a character
        case (s)
            7'h3F: seg2chr = "0"; 7'h06: seg2chr = "1"; 7'h5B: seg2chr = "2";
            7'h4F: seg2chr = "3"; 7'h66: seg2chr = "4"; 7'h6D: seg2chr = "5";
            7'h7D: seg2chr = "6"; 7'h07: seg2chr = "7"; 7'h7F: seg2chr = "8";
            7'h6F: seg2chr = "9"; 7'h77: seg2chr = "A"; 7'h7C: seg2chr = "b";
            7'h39: seg2chr = "C"; 7'h5E: seg2chr = "d"; 7'h79: seg2chr = "E";
            7'h71: seg2chr = "F"; 7'h40: seg2chr = "-"; default: seg2chr = "?";
        endcase
    endfunction

    // press a key, with a bit of bounce at the start
    task press(input [4:0] code);
        integer b;
        begin
            prow = code[4:2];  pcol = code[1:0];
            for (b = 0; b < 2; b = b + 1) begin pressed = 1; #30; pressed = 0; #20; end
            pressed = 1; #2000;  pressed = 0; #3000;
        end
    endtask

    integer errors = 0;
    reg [31:0] disp;
    task expect_display(input [31:0] exp);
        begin
            #200;
            disp = {seg2chr(shown[3]), seg2chr(shown[2]), seg2chr(shown[1]), seg2chr(shown[0])};
            if (disp == exp) $display("  display = \"%s\"   OK", disp);
            else begin $display("  display = \"%s\"   expected \"%s\"  FAIL", disp, exp); errors = errors + 1; end
        end
    endtask

    localparam P = 5'h10, M = 5'h11, X = 5'h12, E = 5'h13;   // the + - x = keys

    integer t0;
    initial begin
        $dumpfile("tb_top.vcd");  $dumpvars(0, tb_top);
        #100 rst_n = 1;
        #2000;
        $display("TEST 1: 12 + 34 =");
        press(1); press(2); press(P); press(3); press(4); press(E);
        expect_display("0046");
        press(E);                                   // any key clears
        $display("TEST 2: FF + 01 =  (carry)");
        press(5'hF); press(5'hF); press(P); press(0); press(1); press(E);
        expect_display("0100");
        press(E);
        $display("TEST 3: 05 - 09 =  (negative)");
        press(5); press(M); press(9); press(E);
        expect_display("-004");
        press(E);
        $display("TEST 4: A7 - 2C =");
        press(5'hA); press(7); press(M); press(2); press(5'hC); press(E);
        expect_display("007b");
        press(E);
        $display("TEST 5: FF x FF =");
        press(5'hF); press(5'hF); press(X); press(5'hF); press(5'hF); press(E);
        expect_display("FE01");
        press(E);
        $display("TEST 6: 1D x 0C =");
        press(1); press(5'hD); press(X); press(0); press(5'hC); press(E);
        expect_display("015C");

        $display("TEST 7: interrupts");
        t0 = dut.u_ram.mem[5];
        #20000;
        if (dut.u_ram.mem[5] > t0) $display("  timer ISR ran: TICKS %0d -> %0d   OK", t0, dut.u_ram.mem[5]);
        else begin $display("  timer ISR did not run  FAIL"); errors = errors + 1; end

        $display("TEST 8: reset in the middle of typing");
        press(E);                                   // clear the last answer first
        press(7); press(8);
        expect_display("0078");
        rst_n = 0; #100; rst_n = 1; #3000;
        expect_display("0000");
        press(2); press(P); press(3); press(E);
        expect_display("0005");

        $display("interrupts taken: INT0 (keypad) = %0d, INT1 (timer) = %0d", n_int0, n_int1);
        if (errors == 0) $display("SYSTEM TEST PASSED"); else $display("SYSTEM TEST FAILED (%0d)", errors);
        $finish;
    end

    // count how many interrupts were taken, just to put in the report
    integer n_int0 = 0, n_int1 = 0;
    always @(posedge clk) begin
        if (dut.iack[0]) n_int0 = n_int0 + 1;
        if (dut.iack[1]) n_int1 = n_int1 + 1;
    end
    initial begin #3000000 $display("TIMEOUT"); $finish; end
endmodule
