`timescale 1ns/1ps
// calc_top.v
// Top level of the calculator. Connects the CPU, flash ROM, SRAM, keypad,
// display, the timer, the interrupt lines and the reset circuit together.
//
// On the real board the clock is a 1 MHz crystal, so the default divider
// values below are for that. In the testbenches I pass much smaller values
// so the simulation doesn't take forever.
module calc_top #(
    parameter PROG        = "program.hex",
    parameter SCAN_DIV    = 1000,    // 1 MHz / 1000 = 1 kHz keypad scan
    parameter REFRESH_DIV = 1000,    // 1 kHz refresh, so each of the 4 digits gets 250 Hz
    parameter TIMER_DIV   = 100000,  // 10 Hz timer interrupt on INT1
    parameter DEBOUNCE    = 10       // 10 scan ticks, about 10 ms
)(
    input        clk,
    input        rst_n,              // reset button, active low
    input  [3:0] col_n,              // keypad columns, these have pull ups
    output [4:0] row_n,              // keypad rows
    output [6:0] seg,                // segments g to a, common cathode so 1 = on
    output [3:0] dig_n               // digit select, active low
);
    // reset
    wire rst;
    reset_sync u_rst (.clk(clk), .rst_n(rst_n), .rst(rst));

    // bus wires
    wire [11:0] addr;
    wire [7:0]  cpu_dout, rom_d, ram_d, io_d;
    reg  [7:0]  cpu_din;
    wire        rd, wr, halted;
    wire [1:0]  irq, iack;

    // address decoding, only the top address bits are needed
    wire sel_rom = (addr[11]    == 1'b0);     // 000 to 7FF
    wire sel_ram = (addr[11:10] == 2'b10);    // 800 to BFF
    wire sel_io  = (addr[11:10] == 2'b11);    // C00 to FFF

    // whichever device is selected drives the CPU data input (basically a mux)
    always @(*)
        if      (sel_rom) cpu_din = rom_d;
        else if (sel_ram) cpu_din = ram_d;
        else              cpu_din = io_d;

    // CPU
    cpu u_cpu (.clk(clk), .rst(rst),
               .addr(addr), .dout(cpu_dout), .din(cpu_din), .rd(rd), .wr(wr),
               .irq(irq), .iack(iack), .halted(halted));

    // memories
    flash_rom #(.INIT_FILE(PROG)) u_rom (.addr(addr[10:0]), .data(rom_d));

    sram u_ram (.clk(clk), .addr(addr[9:0]), .din(cpu_dout),
                .we(wr & sel_ram), .dout(ram_d));

    // clock dividers for keypad scan, display refresh and the timer
    wire scan_tick, refresh_tick, timer_tick;
    tick_gen #(.DIV(SCAN_DIV))    u_t1 (.clk(clk), .rst(rst), .tick(scan_tick));
    tick_gen #(.DIV(REFRESH_DIV)) u_t2 (.clk(clk), .rst(rst), .tick(refresh_tick));
    tick_gen #(.DIV(TIMER_DIV))   u_t3 (.clk(clk), .rst(rst), .tick(timer_tick));

    // keypad
    wire       key_valid, key_ready;
    wire [4:0] key_code;
    keypad_scanner #(.DEBOUNCE(DEBOUNCE)) u_kp (
        .clk(clk), .rst(rst), .scan_tick(scan_tick), .col_n(col_n),
        .row_n(row_n), .key_valid(key_valid), .key_code(key_code));

    // memory mapped I/O registers
    wire [7:0] disp_lo, disp_hi;
    wire       disp_neg;
    io_ports u_io (.clk(clk), .rst(rst), .cs(sel_io), .addr(addr[2:0]),
                   .wdata(cpu_dout), .wr(wr), .rd(rd), .rdata(io_d),
                   .key_valid(key_valid), .key_in(key_code), .key_ready(key_ready),
                   .disp_lo(disp_lo), .disp_hi(disp_hi), .disp_neg(disp_neg));

    // 7 segment display
    display_driver u_disp (.clk(clk), .rst(rst), .refresh_tick(refresh_tick),
                           .value({disp_hi, disp_lo}), .neg(disp_neg),
                           .seg(seg), .dig_n(dig_n));

    // interrupts
    // INT0 is the keypad. It is a level request and goes away once the ISR
    // reads KEY_DATA.
    // INT1 is the timer. A tick sets timer_pend and IACK1 clears it again.
    reg timer_pend;
    always @(posedge clk)
        if (rst)             timer_pend <= 1'b0;
        else if (timer_tick) timer_pend <= 1'b1;
        else if (iack[1])    timer_pend <= 1'b0;

    assign irq = {timer_pend, key_ready};
endmodule
