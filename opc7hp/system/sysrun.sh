#!/bin/bash
# sysrun.sh prog [ram_aw] - build a BCPL program for the OPC7 system and run it on sys_tb.v.
# prog is a name in ../software, opc7/claude-tests or opc7/bcpltests, searched in that order (its
# .sial, with that directory's bcpllib.sial, or the claude-tests one if it has none). The
# program is assembled with opc7sys_rom.s in place of opc7_rom.s. The boot ROM is the boot loader
# (opc7sys_loader.s with opc7sys_rom.s, built here as loader.hex); sysimg.py puts the program's words
# from 0x1000 up in the RAM image (ram_aw: the RAM size the image is checked against, default 20), and
# the run starts with the loader's g command, then the program's .stdin if it has one. With LOAD=1 the
# RAM starts empty and the program is loaded through the loader instead: the commands sysload.py
# --text gives (zero, records, sum), then g. Work files: build/<prog>/ (with LOAD, build/<prog>.load/).
# The UART output (uart.out),
# after the loader's echo of the last g (the last run), is compared with <prog>.expected if there is
# one, else with <prog>.emu.stdout. TIMEOUT seconds (default 3600) stops the simulation. SIMARGS are passed to the
# simulation (e.g. SIMARGS=+resets=2 or +break_at=N: see sys_tb.v). With SDRAM=1 the system's RAM is the
# SDRAM (sdram_ctrl.v, with the model sdram_model.v), in build/<prog>.sdram/; with RATIO=2 too, the CPU
# runs at twice the SDRAM's clock (build/<prog>.sdram.r2/); MHZ (the system clock) and CAP_T (the read
# capture, in system cycles) as in the board build: MHZ=81 RATIO=2 CAP_T=5 is the Tang Nano's default.
p=$1; aw=${2:-20}
d=$(cd "$(dirname "$0")" && pwd); opc=$(cd $d/../.. && pwd)   # the repository root
for s in $d/../software $opc/opc7/claude-tests $opc/opc7/bcpltests; do [ -e $s/$p.sial ] && src=$s && break; done
[ -n "$src" ] || { echo "no $p.sial in software, claude-tests or bcpltests"; exit 2; }
lib=$src/bcpllib.sial; [ -e $lib ] || lib=$opc/opc7/claude-tests/bcpllib.sial
w=$d/build/$p${LOAD:+.load}${SDRAM:+.sdram}${RATIO:+.r$RATIO}${MHZ:+.${MHZ}m}; mkdir -p $w; cd $w   # LOAD and SDRAM runs apart: all can run at once
python3 $opc/bcpl/sial2opc.py --opc7 -f $src/$p.sial -f $lib -s $opc/bcpl/opc7_syslib.s -g $opc/bcpl/ext_sial.h -o > $p.tmp.s || exit 1
cat $opc/include/opc7/macros.s $p.tmp.s $d/opc7sys_rom.s > $p.s && rm $p.tmp.s
python3 $opc/opc7/opc7asm.py -g sparse $p.s $p.hex > $p.lst || { tail -3 $p.lst; exit 1; }
cat $opc/include/opc7/macros.s $d/opc7sys_loader.s $d/opc7sys_rom.s > loader.s
python3 $opc/opc7/opc7asm.py -g sparse loader.s loader.hex > loader.lst || { tail -3 loader.lst; exit 1; }
python3 $d/sysimg.py $p.hex rom.hex ram.hex $aw --rom loader.hex || exit 1
if [ -n "$LOAD" ]; then
  python3 $d/sysload.py $p.hex --text --ram-aw $aw > uart.in 2> load.sum || exit 1
  printf '@01000\n00000000\n' > ram.hex                  # nothing loaded yet
else
  printf 'g\r' > uart.in
fi
[ -e $src/$p.stdin ] && cat $src/$p.stdin >> uart.in
iverilog -o sim ${SDRAM:+-P sys_tb.SDRAM=1} ${RATIO:+-P sys_tb.RATIO=$RATIO} ${MHZ:+-P sys_tb.CLK_KHZ=$(echo "$MHZ * 1000 / 1" | bc)} ${CAP_T:+-P sys_tb.CAP_T=$CAP_T} $d/sys_tb.v $d/opc7hsys.v $d/opc7_uart.v $d/sdram_ctrl.v $d/sdram_model.v $d/../cpu/opc7hpcpu.v || exit 1
timeout ${TIMEOUT:-3600} vvp -n sim $SIMARGS > sim.log
tail -1 sim.log
# the program's output: uart.out after the loader's echo of the last g (so the last run, after any
# +resets or +break_at); with LOAD, the loader must have accepted every command (no '?') before the
# first g and given the image's sum
python3 - $LOAD <<'PY' || exit 1
import sys
out = open('uart.out', errors='replace').read()      # a break can cut a character short
i, j = out.find('> g\n'), out.rfind('> g\n')
if i < 0:
    sys.exit('FAIL: no g in uart.out')
open('prog.out', 'w').write(out[j + 4:])
if len(sys.argv) > 1:
    loader = out[:i].split('\n')
    if '?' in loader:
        sys.exit('FAIL: the loader rejected a command (uart.out)')
    if open('load.sum').read().strip() not in loader:
        sys.exit('FAIL: the loader\'s sum is not the image\'s (uart.out, load.sum)')
PY
exp=$src/$p.expected; [ -e $exp ] || exp=$src/$p.emu.stdout
if [ -e $exp ]; then
  if cmp -s prog.out $exp; then echo "PASS $p: UART output identical to $(basename $exp)${LOAD:+ (loaded through the loader)}"; else echo "FAIL $p: diff $w/prog.out $exp"; exit 1; fi
fi
