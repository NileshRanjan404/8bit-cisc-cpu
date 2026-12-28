`timescale 1ns/1ps
// memory.v
// Models for the external flash ROM (2K x 8) and the SRAM (1K x 8).
//
// Address bus is 12 bits so the full space is 4 KB. This is how I split it:
//   000 to 7FF   flash ROM, 2 KB   (vector table + calculator program)
//   800 to BFF   SRAM, 1 KB        (variables start at 800, stack grows down from BFF)
//   C00 to C04   I/O ports         (keypad and display registers)


// Flash ROM
// Only reads, and the read is asynchronous, so it behaves like a parallel
// NOR flash with CE and OE tied low. The contents come from the hex file
// that asm.py produces.
module flash_rom #(parameter INIT_FILE = "program.hex") (
    input  [10:0] addr,          // A10 to A0
    output [7:0]  data           // D7 to D0
);
    reg [7:0] mem [0:2047];
    initial $readmemh(INIT_FILE, mem);
    assign data = mem[addr];
endmodule


// SRAM
// Read is asynchronous, write happens on the rising edge when we is high.
module sram (
    input        clk,
    input  [9:0] addr,           // A9 to A0
    input  [7:0] din,
    input        we,             // chip select is already ANDed into this in calc_top
    output [7:0] dout
);
    reg [7:0] mem [0:1023];
    always @(posedge clk)
        if (we) mem[addr] <= din;
    assign dout = mem[addr];
endmodule
