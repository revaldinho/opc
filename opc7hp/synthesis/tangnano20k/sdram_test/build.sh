#!/bin/bash
# build.sh - the SDRAM bring-up test's bitstream for the Tang Nano 20K: build/tn20k_sdram_test.fs here.
# Load it with openFPGALoader -b tangnano20k build/tn20k_sdram_test.fs and watch the UART (/dev/ttyUSB1,
# 115200 baud). Simulation: iverilog sdram_test_tb.v sdram_test_core.v ../../../system/sdram_{ctrl,model}.v
# MHZ (default 54; 81, 94.5, 99, 108), RATIO (1 or 2: the SDRAM at MHZ / RATIO), CAP_T (the capture,
# in system clock cycles after the READ: default the measured one, sdram_cap below) and SCLK_PH (the SDRAM clock's rising edge,
# in half system clock cycles after a command is set: default RATIO) choose the build:
# build/<MHZ>m.r<RATIO>.c<CAP_T>.p<SCLK_PH>/ unless all are the defaults.
# sdram_cap MHZ RATIO: the read capture in system cycles (CAP_T), as measured on the board for the
# SDRAM clock MHZ / RATIO: 3 SDRAM cycles at 54 MHz, 2.5 at 40.5 (23/11/2026); others unmeasured
sdram_cap() {
  case $1/$2 in
    54/1) echo 3 ;; 108/2) echo 6 ;; 81/2) echo 5 ;;
    *) echo "no measured SDRAM read capture for $1 MHz / $2: set CAP_T" >&2 ;;
  esac
}
# pll_params MHZ: the PLL's dividers (tn20k_pll.v) and the clock in kHz
pll_params() {
  case $1 in
    54)   echo "0 1 16 54000" ;;
    81)   echo "0 2 8 81000" ;;
    94.5) echo "1 6 8 94500" ;;
    99)   echo "2 10 8 99000" ;;
    108)  echo "0 3 8 108000" ;;
    *)    echo "no PLL setting for $1 MHz (54, 81, 94.5, 99, 108)" >&2; exit 2 ;;
  esac
}
d=$(cd "$(dirname "$0")" && pwd); sys=$(cd $d/../../../system && pwd)
mhz=${MHZ:-54}; ratio=${RATIO:-1}; cap=${CAP_T:-$(sdram_cap $mhz $ratio)}; [ -n "$cap" ] || exit 2; ph=${SCLK_PH:-$ratio}
read idiv fbdiv odiv khz <<< "$(pll_params $mhz)"; [ -n "$khz" ] || exit 2
w=$d/build; [ "$mhz.$ratio.$cap.$ph" = 54.1.3.1 ] || w=$w/${mhz}m.r$ratio.c$cap.p$ph   # (the default here is still 54 MHz, ratio 1)
mkdir -p $w; cd $w
yosys -q -l synth.log -p "read_verilog -DGOWIN $d/tn20k_sdram_test.v $d/sdram_test_core.v $d/../tn20k_pll.v $sys/sdram_ctrl.v; chparam -set CLK_KHZ $khz -set RATIO $ratio -set CAP_T $cap -set SCLK_PH $ph -set PLL_IDIV $idiv -set PLL_FBDIV $fbdiv -set PLL_ODIV $odiv tn20k_sdram_test; synth_gowin -family gw2a -nowidelut -top tn20k_sdram_test -json test.json" > /dev/null || { tail synth.log; exit 1; }
nextpnr-himbaechel --json test.json --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=$d/tn20k_sdram_test.cst \
  --freq $mhz --write pnr.json > pnr.log 2>&1 || { tail pnr.log; exit 1; }
grep -E 'Info:\s+(LUT4|ALU|DFF|IOB|rPLL)\b' pnr.log | sed 's/Info://'
grep 'Max frequency' pnr.log | tail -1
/home/parallels/Documents/claude/sial/apycula-venv/bin/gowin_pack -d GW2A-18C -o tn20k_sdram_test.fs pnr.json || exit 1
echo "bitstream: $w/tn20k_sdram_test.fs"
