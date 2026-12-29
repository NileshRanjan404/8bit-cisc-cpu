# 8-bit CISC Microprocessor & Hexadecimal Calculator (Verilog)

**Nilesh Ranjan Bharti** · Individual project for EE224, IIT Bombay · November 2026

An 8-bit accumulator-based CISC processor written in Verilog. It runs a calculator program from Flash ROM: you type hex numbers on a keypad, and it adds, subtracts (with signed results) and multiplies them, showing the answer on a 4-digit seven-segment display.

The design is verified in simulation with Icarus Verilog. Below, the full system computes FF × FF = FE01, read from the display pins:

![Simulated display output showing FE01](4_Simulation/waveform_images/w7_display.png)

**Try it:** install Icarus Verilog, then run `./run_all.sh` to build the design and run all four testbenches ([details](#12-how-to-run)).

| | |
|---|---|
| Data bus / address bus | 8-bit / 12-bit (4 KB) |
| Instructions | 24, variable length (1, 2 or 3 bytes) |
| Addressing modes | 4: implied, immediate, direct, indirect |
| Control unit | Moore FSM, 20 states |
| Multiply | Single multi-cycle `MUL` (8×8 → 16-bit, shift-and-add) |
| Interrupts | 2 vectored, prioritised (keypad INT0, timer INT1) |
| Memory | 2 KB Flash ROM + 1 KB SRAM + 5 memory-mapped I/O ports |
| I/O | 5×4 keypad (debounced), 4-digit common-cathode 7-segment display |
| Code size | About 700 lines of Verilog in 5 source files (11 modules), plus 280 lines of testbenches |
| Verification | 4 self-checking testbenches, all passing (327,680 ALU checks) |
| Tools | Verilog-2005, Icarus Verilog, GTKWave, Python |
| Report | [Handwritten design report (PDF)](docs/report.pdf) |

---

## Contents

1. [System overview](#1-system-overview)
2. [Datapath](#2-datapath)
3. [Instruction set](#3-instruction-set)
4. [Control unit (FSM)](#4-control-unit-fsm)
5. [Multiplication](#5-multiplication-shift-and-add)
6. [Memory organisation](#6-memory-organisation)
7. [Interrupts](#7-interrupts)
8. [Keypad and display](#8-keypad-and-display)
9. [Timing](#9-timing)
10. [Calculator firmware](#10-calculator-firmware)
11. [Verification and waveforms](#11-verification-and-waveforms)
12. [How to run](#12-how-to-run)
13. [Repository layout](#13-repository-layout)

---

## 1. System overview

![System schematic](docs/figures/fig3_system_schematic.png)

The CPU, Flash ROM, SRAM and I/O ports share a 12-bit address bus and an 8-bit data bus. An address decoder uses A11 and A10 to select one device at a time:

```
ROM_CS = A11'          (000–7FF)
RAM_CS = A11 · A10'    (800–BFF)
IO_CS  = A11 · A10     (C00–FFF), port chosen by A2..A0
```

- **Clock:** 1 MHz. Clock dividers give 1 kHz (keypad scan, display refresh) and 10 Hz (timer interrupt).
- **Reset:** push button with RC power-on reset and a Schmitt trigger, then a 2-flip-flop synchroniser inside the chip. Reset sets PC = 000, SP = BFF, IE = 0.
- **Interrupts:** INT0 from the keypad (key ready), INT1 from the timer.

## 2. Datapath

![Datapath](docs/figures/fig1_datapath.png)

Registers connect through multiplexers to one ALU and to the external buses (a mux-based bus, so there is no tri-state contention).

| Register | Bits | Purpose |
|---|---|---|
| A (accumulator) | 8 | ALU operand 1 and destination of every result |
| B | 8 | High byte of the MUL product; scratch (TAB/TBA) |
| PC | 12 | Program counter (increment or load) |
| IR | 8 | Instruction register: `[7:2]` opcode, `[1:0]` mode |
| EA | 12 | Effective (operand) address |
| OPR | 8 | Operand read from memory or the immediate byte |
| TMP | 8 | Low byte of the pointer in indirect mode |
| SP | 12 | Stack pointer, starts at BFF and grows down |
| MH, MQ, CNT | 8, 8, 4 | Multiplier: partial product, multiplier, step counter |
| FLAGS | 4 + 1 | Z N C V + IE (interrupt enable) |

**ALU** (combinational):

| op | Function | Flags |
|---|---|---|
| 000 | A + B | Z N C V |
| 001 | A − B (C = borrow) | Z N C V |
| 010 | A AND B | Z N |
| 011 | A OR B | Z N |
| 100 | pass B (LDA, TBA, POP) | Z N |
| 101 | 0 − A (NEG) | Z N |

## 3. Instruction set

**Format** (variable length, which is what makes it CISC):

```
Byte 1:  | opcode (6 bits) b7..b2 | mode (2 bits) b1..b0 |
Byte 2:  | imm8  OR  address low byte  A7..A0             |
Byte 3:  | 0 0 0 0 | address high nibble A11..A8          |
```

First byte = opcode × 4 + mode.

| Mode | Name | Length | Operand | Example |
|---|---|---|---|---|
| 00 | Implied | 1 byte | none / registers | `NEG` |
| 01 | Immediate | 2 bytes | the byte itself | `ADD #0x13` |
| 10 | Direct | 3 bytes | M[addr] | `ADD 0x801` |
| 11 | Indirect | 3 bytes | M[ M[addr+1]:M[addr] ] | `ADD (0x880)` |

**Opcode table** (hex = first byte for each mode):

| Opc | Mnemonic | Operation | Imp | Imm | Dir | Ind | Flags |
|---|---|---|---|---|---|---|---|
| 00 | NOP | no operation | 00 | | | | |
| 01 | LDA | A ← M | | 05 | 06 | 07 | Z N |
| 02 | STA | M ← A | | | 0A | 0B | |
| 03 | **ADD** | A ← A + M | | 0D | 0E | 0F | Z N C V |
| 04 | **SUB** | A ← A − M | | 11 | 12 | 13 | Z N C V |
| 05 | **MUL** | {B,A} ← A × M | | 15 | 16 | 17 | Z C |
| 06 | AND | A ← A AND M | | 19 | 1A | 1B | Z N |
| 07 | OR | A ← A OR M | | 1D | 1E | 1F | Z N |
| 08 | CMP | A − M, flags only | | 21 | 22 | 23 | Z N C V |
| 09 | NEG | A ← −A | 24 | | | | Z N |
| 0A | TAB | B ← A | 28 | | | | |
| 0B | TBA | A ← B | 2C | | | | Z N |
| 0C | JMP | PC ← addr | | | 32 | 33 | |
| 0D | JZ | jump if Z = 1 | | | 36 | | |
| 0E | JC | jump if C = 1 | | | 3A | | |
| 0F | JN | jump if N = 1 | | | 3E | | |
| 10 | CALL | push PC, PC ← addr | | | 42 | | |
| 11 | RET | pop PC | 44 | | | | |
| 12 | RETI | pop FLAGS, PC; IE ← 1 | 48 | | | | all |
| 13 | PUSH | M[SP] ← A, SP − 1 | 4C | | | | |
| 14 | POP | SP + 1, A ← M[SP] | 50 | | | | Z N |
| 15 | EI | IE ← 1 | 54 | | | | |
| 16 | DI | IE ← 0 | 58 | | | | |
| 17 | HLT | sleep until interrupt | 5C | | | | |

**Clock cycles:** implied 3 · immediate 4 · direct 6 (5 for STA/JMP) · indirect +2 · MUL +9 · CALL 7 · RET 5 · RETI 6.

## 4. Control unit (FSM)

![Control FSM](docs/figures/fig2_control_fsm.png)

A single Moore FSM (20 states) sequences fetch, decode, operand fetch and execute. Its outputs (RD, WR, mux selects, IACK) depend only on the current state and the opcode.

**Example: `ADD 0x801` (bytes `0E 01 08`), 6 cycles**

| Clock | State | Address | Data | Action |
|---|---|---|---|---|
| 1 | FETCH | 087 | 0E | IR ← 0E, PC ← 088 |
| 2 | DECODE | – | – | opcode 03 = ADD, mode 10 = direct |
| 3 | ADL | 088 | 01 | EA low ← 01 |
| 4 | ADH | 089 | 08 | EA high ← 8 |
| 5 | OPRD | 801 | OPB | OPR ← M[801] |
| 6 | EXEC | – | – | A ← A + OPR, flags updated |

## 5. Multiplication (shift-and-add)

`MUL` is one instruction that runs 8 internal steps. In each step, if bit 0 of MQ is 1, A is added to MH; then {carry, MH, MQ} is shifted right by 1. After 8 steps {MH, MQ} holds the 16-bit product, which is copied to {B, A}.

**0C × 0D = 009C**

| Step | MQ bit 0 | Add? | MH | MQ |
|---|---|---|---|---|
| 1 | 1 | +0C | 06 | 06 |
| 2 | 0 | – | 03 | 03 |
| 3 | 1 | +0C | 07 | 81 |
| 4 | 1 | +0C | 09 | C0 |
| 5 | 0 | – | 04 | E0 |
| 6 | 0 | – | 02 | 70 |
| 7 | 0 | – | 01 | 38 |
| 8 | 0 | – | 00 | 9C |

![MUL waveform](4_Simulation/waveform_images/w4_mul.png)

## 6. Memory organisation

| Address | Device | Contents |
|---|---|---|
| 000–00A | Flash ROM | Vectors: reset 000, INT0 004, INT1 008 |
| 010–0F6 | Flash ROM | Calculator program (247 bytes used, counting from 000) |
| 0F7–7FF | Flash ROM (2 KB) | Free |
| 800–807 | SRAM | Variables: OPA, OPB, OPC, KEYBUF, KEYFLG, TICKS, CUR, TMP |
| BFA–BFF | SRAM (1 KB) | Stack, grows down from BFF |
| C00–C04 | I/O | KEY_DATA, KEY_STAT, DISP_LO, DISP_HI, DISP_CTRL |

**Why these sizes:** the program is 247 bytes, so a 2 KB ROM (the smallest standard size) leaves about 88% free. The worst-case stack is 6 bytes (CALL 2 + interrupt 3 + PUSH 1) plus 8 bytes of variables, so 1 KB of SRAM is plenty. Flash keeps the program with power off, while SRAM holds data that changes.

## 7. Interrupts

| | INT0, keypad | INT1, timer |
|---|---|---|
| Priority | higher | lower |
| Vector | 004 | 008 |
| Cleared by | ISR reading KEY_DATA | IACK1 |
| ISR job | store key, set KEYFLG | count ticks, wake CPU from HLT |

**Entry** (checked only between instructions, when IE = 1): push PC high, PC low and FLAGS; IE ← 0; IACK; PC ← vector. **RETI** pops FLAGS and PC and sets IE ← 1. Worst-case latency is 21 cycles (MUL indirect, 17, plus 4 for entry).

![Interrupt entry](4_Simulation/waveform_images/w5_interrupt.png)
![RETI](4_Simulation/waveform_images/w6_reti.png)

## 8. Keypad and display

**Keypad (5×4)**, code = row × 4 + column:

| | C0 | C1 | C2 | C3 |
|---|---|---|---|---|
| R0 | 0 | 1 | 2 | 3 |
| R1 | 4 | 5 | 6 | 7 |
| R2 | 8 | 9 | A | B |
| R3 | C | D | E | F |
| R4 | + | − | × | = |

Rows are driven low one at a time, and columns are read through pull-ups. A scanner FSM (SCAN → DEBOUNCE → RELEASE) accepts a key only after it has been stable for 10 ms, so contact bounce is ignored.

![Keypad scanner](4_Simulation/waveform_images/w2_keypad.png)

**Display:** 4 common-cathode digits share the segment lines. A 2-bit counter selects one digit at a time (250 Hz per digit). For signed results, a SUB with a borrow runs `NEG` and lights a minus sign on the left digit.

Seven-segment codes (gfedcba): 0 `0111111` · 1 `0000110` · 2 `1011011` · 3 `1001111` · 4 `1100110` · 5 `1101101` · 6 `1111101` · 7 `0000111` · 8 `1111111` · 9 `1101111` · A `1110111` · b `1111100` · C `0111001` · d `1011110` · E `1111001` · F `1110001` · minus `1000000`

![Signed result](4_Simulation/waveform_images/w8_signed.png)

## 9. Timing

![Timing diagram](docs/figures/fig4_timing_add.png)

The bus is synchronous: address, RD/WR and data-out change just after a rising clock edge and are captured on the next one. An SRAM write (STA) happens on the rising edge at the end of EXEC, with WR = 1 and RAM_CS = 1.

![Fetch, decode, execute](4_Simulation/waveform_images/w3_cpu_fetch.png)

## 10. Calculator firmware

Type up to 2 hex digits, an operator (+ − ×), 2 more digits and `=`. Each key arrives through INT0; the main loop sleeps in `HLT` between keys.

```asm
DO_ADD: LDA  OPA          DO_SUB: LDA  OPA           DO_MUL: LDA  OPA
        ADD  OPB                  SUB  OPB                   MUL  OPB     ; {B,A}
        STA  DISP_LO              JC   SUB_NEG               STA  DISP_LO
        JC   ADD_CY               STA  DISP_LO               TBA
        JMP  DONE                 JMP  DONE                  STA  DISP_HI
ADD_CY: LDA  #1           SUB_NEG: NEG                       JMP  DONE
        STA  DISP_HI              STA  DISP_LO
        JMP  DONE                 LDA  #1
                                  STA  DISP_CTRL      ; minus sign
```

Digit entry uses `MUL #0x10` to shift the current number left by 4 bits. The full source is in [`3_Firmware/program.asm`](3_Firmware/program.asm), assembled by a two-pass Python assembler ([`asm.py`](3_Firmware/asm.py)).

## 11. Verification and waveforms

| Testbench | Covers | Result |
|---|---|---|
| `tb_alu` | all 256 × 256 input pairs for ADD, SUB, AND, OR and NEG results, plus Z and C for ADD, C and N for SUB | ✅ 327,680 checks |
| `tb_keypad` | all 20 keys with contact bounce; short glitch rejected | ✅ |
| `tb_cpu` | all addressing modes, memory read/write, stack, CALL/RET, jumps, reset | ✅ |
| `tb_top` | full calculator: keypad → interrupt → firmware → display pins | ✅ |

**Full-system results** (read back from the segment pins):

| Keys | Display |
|---|---|
| `1 2 + 3 4 =` | `0046` |
| `F F + 0 1 =` | `0100` |
| `5 − 9 =` | `-004` |
| `A 7 − 2 C =` | `007b` |
| `F F × F F =` | `FE01` |
| `1 D × 0 C =` | `015C` |
| `7 8`, then reset | `0078` → `0000` |

**ALU** (7F+01 overflow, 05−09 borrow, FF+01 zero/carry):
![ALU](4_Simulation/waveform_images/w1_alu.png)

**Reset during entry:**
![Reset](4_Simulation/waveform_images/w9_reset.png)

The full simulation output is in [`4_Simulation/simulation_log.txt`](4_Simulation/simulation_log.txt).

## 12. How to run

Install Icarus Verilog: `sudo apt install iverilog` on Ubuntu, `brew install icarus-verilog` on macOS, or the [Windows installer](https://bleyer.org/icarus/) (includes GTKWave). Then:

```bash
./run_all.sh      # Linux / macOS
run_all.bat       # Windows
```

Each testbench prints PASS/FAIL and writes a `.vcd` waveform file into `sim/`. Open it with `gtkwave sim/tb_top.vcd`.

## 13. Repository layout

```
1_Verilog_Source/   alu.v, cpu.v, memory.v, peripherals.v, calc_top.v
2_Testbenches/      tb_alu.v, tb_keypad.v, tb_cpu.v, tb_top.v
3_Firmware/         program.asm, isa_test.asm, .hex/.lst, asm.py (assembler)
4_Simulation/       simulation_log.txt, waveform images, simulation_waveforms.pdf
docs/figures/       datapath, FSM, system schematic, timing diagram
docs/report.pdf     handwritten design report + simulation waveforms
run_all.sh / .bat   build and run all testbenches
```
