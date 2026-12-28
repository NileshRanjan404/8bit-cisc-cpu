`timescale 1ns/1ps
// cpu.v
// 8 bit accumulator based CISC processor for the calculator.
//
// Main points:
//   - 8 bit data bus, 12 bit address bus (so 4 KB of address space)
//   - instructions are 1, 2 or 3 bytes long depending on addressing mode
//   - 4 addressing modes: implied, immediate, direct and indirect
//   - MUL is a single instruction but takes 8 extra clocks (shift and add)
//   - the whole control unit is one Moore FSM
//   - two interrupts, INT0 from keypad and INT1 from timer, INT0 has priority
//
// Format of the first byte: bits 7:2 are the opcode, bits 1:0 the mode
//   00 implied     1 byte
//   01 immediate   2 bytes, second byte is the data
//   10 direct      3 bytes, operand is M[addr]
//   11 indirect    3 bytes, operand is M[ {M[addr+1], M[addr]} ]
// For direct/indirect, byte 2 is the low address byte and byte 3 has the
// high 4 bits of the address.
module cpu (
    input             clk,
    input             rst,        // synchronous reset, active high
    // bus
    output reg [11:0] addr,
    output reg [7:0]  dout,       // data going out to memory or I/O
    input      [7:0]  din,        // data coming in from memory or I/O
    output reg        rd,
    output reg        wr,
    // interrupts
    input      [1:0]  irq,        // bit 0 = INT0 keypad, bit 1 = INT1 timer
    output reg [1:0]  iack,       // acknowledge pulse back to whoever asked
    output            halted      // high while sitting in HLT
);
    // opcodes
    localparam NOP  = 6'h00, LDA  = 6'h01, STA  = 6'h02, ADD  = 6'h03,
               SUB  = 6'h04, MUL  = 6'h05, ANDI = 6'h06, ORI  = 6'h07,
               CMP  = 6'h08, NEG  = 6'h09, TAB  = 6'h0A, TBA  = 6'h0B,
               JMP  = 6'h0C, JZ   = 6'h0D, JC   = 6'h0E, JN   = 6'h0F,
               CALL = 6'h10, RET  = 6'h11, RETI = 6'h12, PUSH = 6'h13,
               POP  = 6'h14, EI   = 6'h15, DI   = 6'h16, HLT  = 6'h17;

    // addressing modes
    localparam M_IMP = 2'b00, M_IMM = 2'b01, M_DIR = 2'b10, M_IND = 2'b11;

    // FSM states
    localparam S_FETCH = 5'd0,  S_DECODE = 5'd1,  S_IMM   = 5'd2,  S_ADL   = 5'd3,
               S_ADH   = 5'd4,  S_IND1   = 5'd5,  S_IND2  = 5'd6,  S_OPRD  = 5'd7,
               S_EXEC  = 5'd8,  S_MUL    = 5'd9,  S_MULW  = 5'd10, S_CALL1 = 5'd11,
               S_CALL2 = 5'd12, S_RET1   = 5'd13, S_RET2  = 5'd14, S_RTI   = 5'd15,
               S_INT1  = 5'd16, S_INT2   = 5'd17, S_INT3  = 5'd18, S_HALT  = 5'd19;

    localparam VEC_INT0 = 12'h004,    // where the keypad ISR jump is
               VEC_INT1 = 12'h008,    // where the timer ISR jump is
               SP_INIT  = 12'hBFF;    // stack starts at the top of SRAM and goes down

    // registers
    reg [4:0]  state;
    reg [11:0] PC;
    reg [11:0] SP;         // points at the next free byte on the stack
    reg [11:0] EA;         // effective address, works like the MAR
    reg [7:0]  IR;
    reg [7:0]  A;          // accumulator
    reg [7:0]  B;          // high byte of the MUL answer ends up here
    reg [7:0]  OPR;        // operand, works like the MDR
    reg [7:0]  TMP;        // holds the pointer low byte during indirect mode
    reg        Z, N, C, V; // flags
    reg        IE;         // interrupt enable
    reg [7:0]  MH, MQ;     // used by the multiplier: MH is the upper half, MQ the multiplier / lower half
    reg [3:0]  CNT;        // counts the 8 multiply steps
    reg        ivec;       // 0 if we are servicing INT0, 1 for INT1

    wire [5:0] opc  = IR[7:2];
    wire [1:0] mode = IR[1:0];

    // these instructions need to read an operand from memory before EXEC
    wire needs_opr = (opc == LDA) | (opc == ADD) | (opc == SUB) | (opc == MUL) |
                     (opc == ANDI)| (opc == ORI) | (opc == CMP);

    // some interrupt is pending and interrupts are on
    wire int_req = IE & (irq != 2'b00);

    assign halted = (state == S_HALT);

    // ALU
    reg  [2:0] alu_op;
    reg  [7:0] alu_b;
    wire [7:0] alu_y;
    wire       alu_z, alu_n, alu_c, alu_v;

    alu u_alu (.a(A), .b(alu_b), .op(alu_op),
               .y(alu_y), .z(alu_z), .n(alu_n), .c(alu_c), .v(alu_v));

    // small decoder that turns the opcode into the ALU op
    always @(*) begin
        case (opc)
            ADD:      alu_op = 3'd0;
            SUB, CMP: alu_op = 3'd1;
            ANDI:     alu_op = 3'd2;
            ORI:      alu_op = 3'd3;
            NEG:      alu_op = 3'd5;
            default:  alu_op = 3'd4;     // pass b, used by LDA, TBA, POP
        endcase
        case (opc)                       // choose what goes into ALU input b
            TBA:     alu_b = B;
            POP:     alu_b = din;
            default: alu_b = OPR;
        endcase
    end

    // adder for the shift and add multiplier.
    // every step: if the LSB of MQ is 1 we add A to MH, then the whole
    // {carry, MH, MQ} gets shifted right by one.
    wire [8:0] mul_sum = {1'b0, MH} + (MQ[0] ? {1'b0, A} : 9'd0);

    // Bus control. These are Moore outputs so they only depend on the
    // current state (and IR to know which instruction we are in).
    always @(*) begin
        addr = PC;  dout = 8'h00;  rd = 1'b0;  wr = 1'b0;  iack = 2'b00;
        case (state)
            S_FETCH:              rd = ~int_req;        // read the opcode, unless we are going to take an interrupt
            S_IMM, S_ADL, S_ADH:  rd = 1'b1;            // operand bytes, still from PC
            S_IND1: begin addr = EA;          rd = 1'b1; end   // pointer low byte
            S_IND2: begin addr = EA + 12'd1;  rd = 1'b1; end   // pointer high byte
            S_OPRD: begin addr = EA;          rd = 1'b1; end   // the actual data
            S_EXEC: case (opc)
                STA:  begin addr = EA;          dout = A; wr = 1'b1; end
                PUSH: begin addr = SP;          dout = A; wr = 1'b1; end
                POP:  begin addr = SP + 12'd1;  rd = 1'b1;           end
                default: ;
            endcase
            // CALL and interrupt entry both push the return address, high byte first
            S_CALL1, S_INT1: begin addr = SP; dout = {4'h0, PC[11:8]}; wr = 1'b1; end
            S_CALL2, S_INT2: begin addr = SP; dout = PC[7:0];          wr = 1'b1; end
            S_INT3:          begin addr = SP; dout = {4'h0, Z, N, C, V}; wr = 1'b1; end
            // popping goes the other way: flags (only for RETI), PC low, PC high
            S_RTI, S_RET1, S_RET2: begin addr = SP + 12'd1; rd = 1'b1; end
            default: ;
        endcase
        if (state == S_INT1)
            iack = ivec ? 2'b10 : 2'b01;
    end

    // Control FSM and all the register transfers
    always @(posedge clk) begin
        if (rst) begin
            state <= S_FETCH;  PC <= 12'h000;  SP <= SP_INIT;  EA <= 12'h000;
            IR <= 8'h00;  A <= 8'h00;  B <= 8'h00;  OPR <= 8'h00;  TMP <= 8'h00;
            Z <= 1'b0;  N <= 1'b0;  C <= 1'b0;  V <= 1'b0;  IE <= 1'b0;
            MH <= 8'h00;  MQ <= 8'h00;  CNT <= 4'd0;  ivec <= 1'b0;
        end else begin
            case (state)
            // fetch: IR gets M[PC] and PC goes up by 1
            S_FETCH:
                // interrupts are only checked here, i.e. between instructions.
                // if both are pending INT0 is taken first.
                if (int_req) begin
                    ivec  <= ~irq[0];
                    state <= S_INT1;
                end else begin
                    IR    <= din;
                    PC    <= PC + 12'd1;
                    state <= S_DECODE;
                end
            // decode: where we go next depends on the addressing mode
            S_DECODE:
                case (mode)
                    M_IMP:   state <= S_EXEC;
                    M_IMM:   state <= S_IMM;
                    default: state <= S_ADL;       // direct and indirect both start here
                endcase
            S_IMM: begin                           // grab the immediate byte
                OPR <= din;  PC <= PC + 12'd1;  state <= S_EXEC;
            end
            S_ADL: begin                           // low byte of address
                EA[7:0] <= din;  PC <= PC + 12'd1;  state <= S_ADH;
            end
            S_ADH: begin                           // high 4 bits of address
                EA[11:8] <= din[3:0];  PC <= PC + 12'd1;
                if (mode == M_IND)  state <= S_IND1;
                else if (needs_opr) state <= S_OPRD;
                else                state <= S_EXEC;
            end
            S_IND1: begin                          // pointer low byte
                TMP <= din;  state <= S_IND2;
            end
            S_IND2: begin                          // now EA is the pointer itself
                EA    <= {din[3:0], TMP};
                state <= needs_opr ? S_OPRD : S_EXEC;
            end
            S_OPRD: begin                          // read the operand at EA
                OPR <= din;  state <= S_EXEC;
            end
            // execute
            S_EXEC: begin
                state <= S_FETCH;                  // most instructions go straight back to fetch
                case (opc)
                    LDA, ANDI, ORI, NEG, TBA: begin
                        A <= alu_y;  Z <= alu_z;  N <= alu_n;
                    end
                    ADD, SUB: begin
                        A <= alu_y;  Z <= alu_z;  N <= alu_n;  C <= alu_c;  V <= alu_v;
                    end
                    CMP: begin                     // same as SUB but A is not written
                        Z <= alu_z;  N <= alu_n;  C <= alu_c;  V <= alu_v;
                    end
                    MUL: begin                     // set up and start the 8 step multiply
                        MH <= 8'h00;  MQ <= OPR;  CNT <= 4'd8;  state <= S_MUL;
                    end
                    TAB:  B <= A;
                    JMP:  PC <= EA;
                    JZ:   if (Z) PC <= EA;
                    JC:   if (C) PC <= EA;
                    JN:   if (N) PC <= EA;
                    CALL: state <= S_CALL1;
                    RET:  state <= S_RET1;
                    RETI: state <= S_RTI;
                    PUSH: SP <= SP - 12'd1;        // the write to M[SP] happens in this same cycle
                    POP: begin                     // A gets M[SP+1]
                        A <= alu_y;  Z <= alu_z;  N <= alu_n;  SP <= SP + 12'd1;
                    end
                    EI:   IE <= 1'b1;
                    DI:   IE <= 1'b0;
                    HLT:  state <= S_HALT;
                    default: ;                     // NOP and anything unused
                endcase
            end
            // multiply, one step per clock, 8 clocks total
            S_MUL: begin
                MH  <= mul_sum[8:1];
                MQ  <= {mul_sum[0], MQ[7:1]};
                CNT <= CNT - 4'd1;
                if (CNT == 4'd1) state <= S_MULW;
            end
            S_MULW: begin                          // 16 bit answer goes into {B, A}
                A <= MQ;  B <= MH;
                Z <= ({MH, MQ} == 16'h0000);
                N <= 1'b0;
                C <= (MH != 8'h00);                // C=1 if the answer doesn't fit in 8 bits
                V <= 1'b0;
                state <= S_FETCH;
            end
            // CALL: push PC then jump
            S_CALL1: begin SP <= SP - 12'd1;  state <= S_CALL2; end
            S_CALL2: begin SP <= SP - 12'd1;  PC <= EA;  state <= S_FETCH; end
            // RET and RETI: pop things back off the stack
            S_RTI:  begin {Z, N, C, V} <= din[3:0];  SP <= SP + 12'd1;
                          IE <= 1'b1;  state <= S_RET1; end
            S_RET1: begin PC[7:0]  <= din;        SP <= SP + 12'd1;  state <= S_RET2;  end
            S_RET2: begin PC[11:8] <= din[3:0];   SP <= SP + 12'd1;  state <= S_FETCH; end
            // interrupt entry: push PC and flags, turn off IE, jump to vector
            S_INT1: begin SP <= SP - 12'd1;  state <= S_INT2; end
            S_INT2: begin SP <= SP - 12'd1;  state <= S_INT3; end
            S_INT3: begin
                SP <= SP - 12'd1;  IE <= 1'b0;
                PC <= ivec ? VEC_INT1 : VEC_INT0;
                state <= S_FETCH;
            end
            // HLT: just wait here until some interrupt comes
            S_HALT:
                if (int_req) begin
                    ivec  <= ~irq[0];
                    state <= S_INT1;
                end
            default: state <= S_FETCH;
            endcase
        end
    end
endmodule
