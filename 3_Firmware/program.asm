; program.asm
; Firmware for the hex calculator, this is what sits in the flash ROM.
;
; How to use it:
;   type up to 2 hex digits for the first number, press + - or x,
;   type up to 2 hex digits for the second number, then press =.
;   The answer shows on the 4 digits.
;     ADD gives 000 to 1FE
;     SUB gives -FF to +FF (minus sign on the left digit)
;     MUL gives 0000 to FE01
;   After that any key clears it and you can start again.
;
; Keys come in through INT0 (keypad interrupt). INT1 is the timer, it just
; counts ticks but it also wakes the CPU up from HLT.

; I/O ports
.equ KEY_DATA   0xC00
.equ KEY_STAT   0xC01
.equ DISP_LO    0xC02
.equ DISP_HI    0xC03
.equ DISP_CTRL  0xC04
; variables in SRAM
.equ OPA        0x800      ; first number
.equ OPB        0x801      ; second number
.equ OPC        0x802      ; which operator (10h = +, 11h = -, 12h = x)
.equ KEYBUF     0x803      ; last key the ISR got
.equ KEYFLG     0x804      ; set to 1 when there is a new key
.equ TICKS      0x805      ; timer interrupt count
.equ CUR        0x806      ; number currently being typed
.equ TMP        0x807      ; scratch
; key codes for the operator keys
.equ K_ADD      0x10
.equ K_SUB      0x11
.equ K_MUL      0x12
.equ K_EQU      0x13

; vector table
        .org 0x000
        JMP  MAIN               ; reset
        NOP
        .org 0x004
        JMP  ISR_KEY            ; INT0, keypad
        NOP
        .org 0x008
        JMP  ISR_TMR            ; INT1, timer

; main program
        .org 0x010
MAIN:   LDA  #0
        STA  KEYFLG
        STA  TICKS
        EI                      ; turn interrupts on

NEWCALC: LDA #0                 ; clear the number and the display
        STA  CUR
        STA  DISP_LO
        STA  DISP_HI
        STA  DISP_CTRL

LOOP_A: CALL GETKEY             ; key code comes back in A
        CMP  #K_ADD
        JC   DIG_A              ; less than 10h means it is a hex digit
        CMP  #K_EQU
        JZ   LOOP_A             ; = pressed before any operator, just ignore it
        STA  OPC                ; save the operator
        LDA  CUR
        STA  OPA                ; first number is done
        LDA  #0
        STA  CUR
        STA  DISP_LO

LOOP_B: CALL GETKEY
        CMP  #K_ADD
        JC   DIG_B              ; digit
        CMP  #K_EQU
        JZ   EQUALS
        JMP  LOOP_B             ; another operator key, ignore

DIG_A:  CALL SHIFTIN
        JMP  LOOP_A
DIG_B:  CALL SHIFTIN
        JMP  LOOP_B

; = was pressed, work out which operation to do
EQUALS: LDA  CUR
        STA  OPB
        LDA  OPC
        CMP  #K_ADD
        JZ   DO_ADD
        CMP  #K_SUB
        JZ   DO_SUB

DO_MUL: LDA  OPA                ; {B,A} = OPA x OPB, only one instruction needed
        MUL  OPB
        STA  DISP_LO
        TBA
        STA  DISP_HI
        JMP  DONE

DO_ADD: LDA  OPA
        ADD  OPB
        STA  DISP_LO            ; STA leaves the flags alone so carry is still valid
        JC   ADD_CY
        JMP  DONE
ADD_CY: LDA  #1                 ; carry is the 9th bit of the answer
        STA  DISP_HI
        JMP  DONE

DO_SUB: LDA  OPA
        SUB  OPB
        JC   SUB_NEG            ; borrow means the answer is negative
        STA  DISP_LO
        JMP  DONE
SUB_NEG: NEG                    ; take 2's complement to get the size of it
        STA  DISP_LO
        LDA  #1
        STA  DISP_CTRL          ; put the minus sign on the left digit

DONE:   CALL GETKEY             ; wait for any key, then start over
        JMP  NEWCALC

; SHIFTIN: CUR = (CUR << 4) | digit, the digit is in A when this is called
SHIFTIN: STA TMP
        LDA  CUR
        MUL  #0x10              ; no shift instruction, so multiply by 16 instead
        OR   TMP
        STA  CUR
        STA  DISP_LO            ; show the number as it is typed
        RET

; GETKEY: waits for a key and returns its code in A
GETKEY: LDA  KEYFLG
        JZ   GK_WAIT
        LDA  #0
        STA  KEYFLG
        LDA  KEYBUF
        RET
GK_WAIT: HLT                    ; sleep till INT0 or INT1 comes
        JMP  GETKEY

; interrupt routines

; INT0, keypad. Reading KEY_DATA also clears the interrupt request.
ISR_KEY: PUSH                   ; save A, the hardware already saved PC and flags
        LDA  KEY_DATA
        STA  KEYBUF
        LDA  #1
        STA  KEYFLG
        POP
        RETI

; INT1, timer. Just adds 1 to TICKS.
ISR_TMR: PUSH
        LDA  TICKS
        ADD  #1
        STA  TICKS
        POP
        RETI
