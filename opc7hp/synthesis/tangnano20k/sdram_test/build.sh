#!/bin/bash
# build.sh - the SDRAM bring-up test's bitstream for the Tang Nano 20K: build/tn20k_sdram_test.fs here.
# Load it with openFPGALoader -b tangnano20k build/tn20k_sdram_test.fs and watch the UART (/dev/ttyUSB1,
# 115200 baud). Simulation: iverilog sdram_test_tb.v sdram_test_core.v ../../../system/sdram_{ctrl,model}.v
d=$(cd "$(dirname "$0")" && pwd); sys=$(cd $d/../../../system && pwd); mkdir -p $d/build; cd $d/build
yosys -q -l synth.log -p "read_verilog -DGOWIN $d/tn20k_sdram_test.v $d/sdram_test_core.v $d/../tn20k_pll.v $sys/sdram_ctrl.v; synth_gowin -family gw2a -nowidelut -top tn20k_sdram_test -json test.json" > /dev/null || { tail synth.log; exit 1; }
nextpnr-himbaechel --json test.json --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=$d/tn20k_sdram_test.cst \
  --freq 54 --write pnr.json > pnr.log 2>&1 || { tail pnr.log; exit 1; }
grep -E 'Info:\s+(LUT4|ALU|DFF|IOB|rPLL)\b' pnr.log | sed 's/Info://'
grep 'Max frequency' pnr.log | tail -1
/home/parallels/Documents/claude/sial/apycula-venv/bin/gowin_pack -d GW2A-18C -o tn20k_sdram_test.fs pnr.json || exit 1
echo "bitstream: $d/build/tn20k_sdram_test.fs"
