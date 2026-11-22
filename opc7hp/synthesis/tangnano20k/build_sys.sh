#!/bin/bash
# build_sys.sh loader [synth options] - Tang Nano 20K bitstream of the OPC7 system with the boot loader
# in its ROM and its RAM in the SDRAM (1M words): the bitstream to keep on the board, programs being
# sent by ../../system/sysload.py --ram-aw 20.
# BRAM=1 build_sys.sh loader|prog - the system as before 22/11/2026, its RAM 16K words of block RAM:
# empty, or with prog in it (built by ../../system/sysrun.sh first, which also checks it in
# simulation; the image is checked against the 16K words); at reset the loader's g runs it. Work files: build/<prog>/ here. Prints the resources and
# Fmax, and the bitstream's name. Load it with: openFPGALoader -b tangnano20k build/<prog>/tn20k_sys.fs
# (into SRAM, lost at power off; -f writes the flash instead)
p=$1; shift; opts="${*:--nowidelut}"
d=$(cd "$(dirname "$0")" && pwd); sys=$(cd $d/../../system && pwd); cpu=$(cd $d/../../cpu && pwd); w=$d/build/$p${BRAM:+.bram}
opc=$(cd $d/../../.. && pwd)
[ $p = loader ] || [ -n "$BRAM" ] || { echo "the SDRAM can't be loaded from a bitstream: build the loader, or use BRAM=1"; exit 2; }
[ $p = loader ] || [ -e $sys/build/$p/$p.hex ] || { echo "run ../../system/sysrun.sh $p first"; exit 2; }
mkdir -p $w; cd $w
cat $opc/include/opc7/macros.s $sys/opc7sys_loader.s $sys/opc7sys_rom.s > loader.s
python3 $opc/opc7/opc7asm.py -g sparse loader.s loader.hex > loader.lst || { tail -3 loader.lst; exit 1; }
if [ $p = loader ]; then
  python3 $sys/sysimg.py loader.hex rom.hex ram.hex 14 || exit 1        # the loader alone: RAM empty
  printf '@01000\n00000000\n' > ram.hex
else
  python3 $sys/sysimg.py $sys/build/$p/$p.hex rom.hex ram.hex 14 --rom loader.hex || exit 1
fi
yosys -q -l synth.log -p "read_verilog -DGOWIN ${BRAM:+-DBRAM_ONLY} $d/tn20k_sys.v $d/tn20k_pll.v $sys/opc7hsys.v $sys/opc7_uart.v $sys/sdram_ctrl.v $cpu/opc7hpcpu.v; synth_gowin -family gw2a $opts -top tn20k_sys -json sys.json" > /dev/null || { tail synth.log; exit 1; }
nextpnr-himbaechel --json sys.json --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=$d/tn20k_sys.cst \
  --freq 54 --write pnr.json > pnr.log 2>&1 || { tail pnr.log; exit 1; }
grep -E 'Info:\s+(LUT4|ALU|DFF|RAM16SDP4|BSRAM|rPLL|PLL)\b' pnr.log | sed 's/Info://'
grep 'Max frequency' pnr.log | tail -2
/home/parallels/Documents/claude/sial/apycula-venv/bin/gowin_pack -d GW2A-18C -o tn20k_sys.fs pnr.json || exit 1
echo "bitstream: $w/tn20k_sys.fs"
