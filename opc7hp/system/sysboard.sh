#!/bin/bash
# sysboard.sh [prog...] - run programs on the board through the boot loader (sysload.py), one at a
# time, and check each one's output as sysrun.sh does: with <prog>.expected if there is one, else
# <prog>.emu.stdout, and with its .stdin sent to it. The images are the ones sysrun.sh (or sysall.sh)
# built in build/<prog>/; with no arguments, every one there. A program whose image doesn't fit the
# board's RAM is skipped. PORT (default /dev/ttyUSB1), RAM_AW (default 20, the Tang Nano 20K's SDRAM
# system; 14 for its block RAM one) and IDLE (seconds of quiet that end a run, default 30: from the
# uncached SDRAM, heapqsort's sorts run silently for longer than 15 s) are passed on. The board must
# have the loader bitstream (../synthesis/tangnano20k/build_sys.sh loader). Results: build/board.txt.
d=$(cd "$(dirname "$0")" && pwd); opc=$(cd $d/../.. && pwd); cd $d
progs="$*"
[ -n "$progs" ] || progs=$(for f in build/*/*.hex; do p=$(basename $(dirname $f)); [ "$f" = "build/$p/$p.hex" ] && echo $p; done)
: > build/board.txt
for p in $progs; do
  src=; for s in $d/../software $opc/opc7/claude-tests $opc/opc7/bcpltests; do [ -e $s/$p.sial ] && src=$s && break; done
  exp=$src/$p.expected; [ -e $exp ] || exp=$src/$p.emu.stdout
  [ -n "$src" ] && [ -e $exp ] && [ -e build/$p/$p.hex ] || { echo "SKIP $p: no image or expected output" | tee -a build/board.txt; continue; }
  st=; [ -e $src/$p.stdin ] && st="--stdin $src/$p.stdin"
  r=$(python3 $d/sysload.py build/$p/$p.hex --port ${PORT:-/dev/ttyUSB1} --ram-aw ${RAM_AW:-20} --idle ${IDLE:-30} \
      --expect $exp --out build/$p/board.out $st 2>&1)
  case "$r" in
    *PASS*) echo "PASS $p" ;;
    *"beyond a"*) echo "SKIP $p: ${r##*: }" ;;
    *) echo "FAIL $p: $(echo "$r" | tail -1)" ;;
  esac | tee -a build/board.txt
done
n=$(grep -c . build/board.txt); np=$(grep -c '^PASS' build/board.txt); ns=$(grep -c '^SKIP' build/board.txt)
echo "sysboard: $np pass, $((n - np - ns)) fail, $ns skipped (of $n)"
[ $np = $((n - ns)) ]
