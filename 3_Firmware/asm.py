#!/usr/bin/env python3
"""
Small two pass assembler I wrote for this 8 bit CPU.

How to run:
    python3 asm.py program.asm program.hex
It also writes program.lst next to the hex file.

Line format:   LABEL:  MNEMONIC operand   ; comment

Operand types:
    #value     immediate   (mode 01)
    value      direct      (mode 10)
    (value)    indirect    (mode 11)
    nothing    implied     (mode 00)

A value can be 0x1F, 31, or a label / .equ name. NAME+offset also works.

Directives:
    .org addr
    .equ NAME value
    .byte v, v, ...
    .word v          (12 bit, stored low byte then high)
"""
import sys

OPC = {'NOP':0x00,'LDA':0x01,'STA':0x02,'ADD':0x03,'SUB':0x04,'MUL':0x05,'AND':0x06,
       'OR':0x07,'CMP':0x08,'NEG':0x09,'TAB':0x0A,'TBA':0x0B,'JMP':0x0C,'JZ':0x0D,
       'JC':0x0E,'JN':0x0F,'CALL':0x10,'RET':0x11,'RETI':0x12,'PUSH':0x13,'POP':0x14,
       'EI':0x15,'DI':0x16,'HLT':0x17}

def parse(src):
    # split each line into (line no, original text, label, rest)
    out = []
    for n, raw in enumerate(src.splitlines(), 1):
        line = raw.split(';')[0].strip()
        label = None
        if ':' in line:
            label, line = line.split(':', 1)
            label, line = label.strip(), line.strip()
        out.append((n, raw, label, line))
    return out

def val(tok, sym):
    tok = tok.strip()
    if '+' in tok:                       # things like R+3
        a, b = tok.split('+', 1); return val(a, sym) + val(b, sym)
    if tok in sym: return sym[tok]
    return int(tok, 0)

def size(line):
    # how many bytes this line takes, needed in pass 1 for the label addresses
    if not line: return 0
    p = line.split(None, 1); m = p[0].upper()
    if m == '.BYTE': return len(p[1].split(','))
    if m == '.WORD': return 2
    if m in ('.ORG', '.EQU'): return 0
    if len(p) == 1: return 1
    return 2 if p[1].strip().startswith('#') else 3

def encode(line, sym):
    p = line.split(None, 1); m = p[0].upper()
    if m == '.BYTE': return [val(v, sym) & 0xFF for v in p[1].split(',')]
    if m == '.WORD': v = val(p[1], sym); return [v & 0xFF, (v >> 8) & 0x0F]
    op = OPC[m]
    if len(p) == 1: return [op << 2 | 0]
    a = p[1].strip()
    if a.startswith('#'): return [op << 2 | 1, val(a[1:], sym) & 0xFF]
    mode = 2
    if a.startswith('('): mode, a = 3, a.strip('()')
    v = val(a, sym)
    return [op << 2 | mode, v & 0xFF, (v >> 8) & 0x0F]

def main(src, hexf):
    lines = parse(open(src).read())
    sym, pc = {}, 0
    for n, raw, label, line in lines:                 # pass 1, just find the symbols
        if line.lower().startswith('.equ'):
            _, name, v = line.split(None, 2); sym[name] = int(v, 0); continue
        if line.lower().startswith('.org'):
            pc = int(line.split()[1], 0)
        if label: sym[label] = pc
        pc += size(line)
    mem = [0] * 2048; lst = []; pc = 0
    for n, raw, label, line in lines:                 # pass 2, actually generate the bytes
        low = line.lower()
        if low.startswith('.org'): pc = int(line.split()[1], 0)
        if not line or low.startswith(('.org', '.equ')):
            lst.append(f"{'':16}{raw}"); continue
        b = encode(line, sym)
        for i, x in enumerate(b): mem[pc + i] = x
        lst.append(f"{pc:03X}: {' '.join(f'{x:02X}' for x in b):10} {raw}")
        pc += len(b)
    open(hexf, 'w').write('\n'.join(f'{x:02X}' for x in mem) + '\n')
    open(hexf.rsplit('.', 1)[0] + '.lst', 'w').write('\n'.join(lst) + '\n')
    print(f"{src}: {pc} bytes used, {len(sym)} symbols")

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
