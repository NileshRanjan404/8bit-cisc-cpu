; isa_test.asm
; Test program for the instruction set. Goes through all the addressing
; modes, the ALU flags, MUL, the stack and CALL/RET. Every result is stored
; in SRAM starting at 0x900 and tb_cpu.v checks them after HLT.

.equ R      0x900          ; results go here
.equ PTR    0x880          ; pointer for testing indirect mode
.equ DATA   0x890

        .org 0x000
        JMP  START
        .org 0x020
START:  LDA  #0x25         ; immediate
        STA  DATA          ; direct write, M[890] = 25
        LDA  #0x90
        STA  PTR           ; pointer low = 90
        LDA  #0x08
        STA  PTR+1         ; pointer high = 08, so pointer is 0x890
        LDA  (PTR)         ; indirect read, A = 25
        ADD  #0x13         ; A = 38
        STA  R             ; R0 = 38
        SUB  DATA          ; 38 - 25 = 13
        STA  R+1           ; R1 = 13
        LDA  #0x0C
        MUL  #0x0D         ; 0C x 0D = 009C
        STA  R+2           ; R2 = 9C
        LDA  #0xFF
        MUL  (PTR)         ; FF x 25 = 24DB, operand through the pointer
        STA  R+3           ; R3 = DB
        TBA
        STA  R+4           ; R4 = 24
        LDA  #0x05
        SUB  #0x09         ; 05 - 09 = FC and borrow is set
        JC   NEGOK
        JMP  FAIL
NEGOK:  NEG                ; gives 04
        STA  R+5           ; R5 = 04
        LDA  #0xF0
        AND  #0x3C         ; 30
        OR   #0x05         ; 35
        STA  (PTR)         ; indirect write, M[890] = 35
        LDA  DATA
        STA  R+6           ; R6 = 35
        LDA  #0x77
        PUSH
        LDA  #0x00
        POP                ; A should be 77 again
        STA  R+7           ; R7 = 77
        CALL SUBR          ; comes back with A = 5A
        STA  R+8           ; R8 = 5A
        LDA  #0x7F
        ADD  #0x01         ; 80, signed overflow and N = 1
        JN   NOK
        JMP  FAIL
NOK:    CMP  #0x80
        JZ   PASS
FAIL:   LDA  #0xEE
        STA  R+15
        HLT
PASS:   LDA  #0xAA
        STA  R+15          ; R15 = AA means all the branches worked
        HLT

SUBR:   LDA  #0x5A
        RET
