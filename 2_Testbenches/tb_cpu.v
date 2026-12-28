// tb_cpu.v
// Loads isa_test.hex into the full system, lets it run till HLT and then
// checks the results it left in SRAM.
// What gets tested: immediate, direct and indirect modes, memory reads and
// writes, ADD SUB MUL, AND OR NEG, the flags, PUSH/POP, CALL/RET, the
// conditional jumps, and reset at the end.
`timescale 1ns/1ps
module tb_cpu;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    wire [4:0] row_n;  wire [6:0] seg;  wire [3:0] dig_n;

    calc_top #(.PROG("isa_test.hex"), .SCAN_DIV(4), .REFRESH_DIV(4),
               .TIMER_DIV(50000), .DEBOUNCE(3))
        dut (.clk(clk), .rst_n(rst_n), .col_n(4'hF), .row_n(row_n), .seg(seg), .dig_n(dig_n));

    integer errors = 0;
    task check(input [11:0] a, input [7:0] exp, input [8*16-1:0] name);
        begin
            if (dut.u_ram.mem[a[9:0]] === exp)
                $display("%-16s M[%h] = %h  OK", name, a, exp);
            else begin
                $display("%-16s M[%h] = %h  expected %h  FAIL", name, a, dut.u_ram.mem[a[9:0]], exp);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        $dumpfile("tb_cpu.vcd");  $dumpvars(0, tb_cpu);
        #45 rst_n = 1;                                   // let go of reset
        wait (dut.u_cpu.halted);  #20;
        check(12'h900, 8'h38, "ADD imm");
        check(12'h901, 8'h13, "SUB dir");
        check(12'h902, 8'h9C, "MUL imm (lo)");
        check(12'h903, 8'hDB, "MUL ind (lo)");
        check(12'h904, 8'h24, "MUL ind (hi B)");
        check(12'h905, 8'h04, "SUB borrow+NEG");
        check(12'h906, 8'h35, "AND/OR/STA ind");
        check(12'h907, 8'h77, "PUSH/POP");
        check(12'h908, 8'h5A, "CALL/RET");
        check(12'h90F, 8'hAA, "JC/JN/JZ flags");
        if (dut.u_cpu.SP !== 12'hBFF) begin errors = errors + 1; $display("SP not restored FAIL"); end
        // reset check: press reset again, CPU should go back to address 000
        rst_n = 0; #30;
        if (dut.u_cpu.PC !== 12'h000 || dut.u_cpu.A !== 8'h00) begin
            errors = errors + 1; $display("RESET FAIL");
        end else $display("reset: PC=000 A=00 SP=%h  OK", dut.u_cpu.SP);
        rst_n = 1;
        if (errors == 0) $display("CPU ISA TEST PASSED"); else $display("CPU ISA TEST FAILED (%0d)", errors);
        $finish;
    end
    initial begin #2000000 $display("TIMEOUT"); $finish; end
endmodule
