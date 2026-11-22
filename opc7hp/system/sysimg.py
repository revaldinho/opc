#!/usr/bin/env python3
'''
sysimg.py - split an OPC7 program image for the OPC7 system (opc7hsys.v)

  sysimg.py prog.hex rom.hex ram.hex [ram_aw] [--rom loader.hex]

prog.hex is opc7asm.py output ($readmemh format: '@addr' sets the word address, then hex words).
Words below 0x1000 go to rom.hex (4096 words, the boot ROM); the rest to ram.hex, at their address
modulo 2**ram_aw (default 20: the whole space), as the system's RAM repeats through the space.
Fails if two words land on the same RAM word or the program doesn't fit.

With --rom, the boot ROM is taken from loader.hex instead (the boot loader, opc7sys_loader.s, built
with opc7sys_rom.s) and the program gives only the RAM. The program's own words below 0x1000 (the
character routines and MOS entry points it was assembled with, and sial2opc.py's reset stub at 0,
which the loader replaces) must then agree with the loader's, apart from that stub.
'''
import sys

def read_hex(f):
    '''{address: word} for the non-zero words of a $readmemh image'''
    words, adr = {}, 0
    for x in open(f).read().split():
        if x[0] == '@':
            adr = int(x[1:], 16)
            continue
        w = int(x, 16) & 0xFFFFFFFF
        if w:
            words[adr] = w
        adr += 1
    return words

def main():
    args = sys.argv[1:]
    loader = None
    if '--rom' in args:
        i = args.index('--rom')
        loader = args[i + 1]
        del args[i:i + 2]
    if len(args) < 3:
        sys.exit(__doc__)
    src, romf, ramf = args[0:3]
    aw = int(args[3]) if len(args) > 3 else 20
    prog = read_hex(src)
    rom, ram = [0] * 4096, {}
    for adr, w in sorted(prog.items()):
        if adr < 0x1000:
            rom[adr] = w
        else:
            i = adr & ((1 << aw) - 1)
            if i < 0x1000:
                sys.exit('sysimg.py: word at 0x%05x lands under the ROM in a %d word RAM' % (adr, 1 << aw))
            if i in ram and ram[i] != w:
                sys.exit('sysimg.py: words at 0x%05x and another address share RAM word 0x%05x' % (adr, i))
            ram[i] = w
    if loader:
        lrom = [0] * 4096
        for adr, w in read_hex(loader).items():
            if adr >= 0x1000:
                sys.exit('sysimg.py: %s has a word at 0x%05x, beyond the ROM' % (loader, adr))
            lrom[adr] = w
        # the reset stub sial2opc.py puts at 0 (lmov r14 / mov pc to 0x1000) is replaced by the loader
        bad = [a for a in range(0x10, 0x1000) if rom[a] and rom[a] != lrom[a]]
        if bad:
            sys.exit('sysimg.py: the program\'s ROM words differ from %s\'s, first at 0x%03x: assemble it with '
                     'the same opc7sys_rom.s' % (loader, bad[0]))
        rom = lrom
    with open(romf, 'w') as f:
        f.write('\n'.join('%08x' % w for w in rom) + '\n')
    with open(ramf, 'w') as f:
        last = None
        for i in sorted(ram):
            if i != last:
                f.write('@%05x\n' % i)
            f.write('%08x\n' % ram[i])
            last = i + 1
    used = max(a for a in range(4096) if rom[a]) if any(rom) else 0
    print('sysimg.py: ROM to 0x%03x%s, RAM %d words (0x%05x-0x%05x)' % (used, ' (the loader)' if loader else '',
          len(ram), min(ram, default=0), max(ram, default=0)))

main()
