# Tang Nano 20K

The OPC7 system (`../../system`) on the Sipeed Tang Nano 20K (Gowin GW2AR-LV18QN88C8/I7).

| File | |
|---|---|
| `tn20k_sys.v`, `tn20k_sys.cst` | system top level and its pins: 54 MHz from the PLL, the RAM in the in-package SDRAM (1M words; or 16K words of block RAM with `BRAM_ONLY`), UART on the USB serial bridge at 115200 baud, button S1 as reset, LED5 lit when the CPU halts |
| `tn20k_pll.v` | the 27 to 54 MHz PLL |
| `build_sys.sh loader` | the bitstream to keep on the board: the boot loader in ROM, the RAM in SDRAM (`build/loader/tn20k_sys.fs`) |
| `BRAM=1 build_sys.sh loader\|prog` | the block RAM system (16K words) as before, empty or with a program already in RAM: `build/<prog>.bram/tn20k_sys.fs` (run `../../system/sysrun.sh prog` first) |
| `sdram_test/` | the SDRAM bring-up test (see SDRAM below) |
| `tangnano20k.cst` | pins for the CPU-only test tops in `../tops` (the `../Makefile` figures) |
| `results.txt` | resource and Fmax figures from `../Makefile` |

The UART pins (69 FPGA TX, 70 FPGA RX) and button S1 (pin 88) follow Sipeed's examples and were
checked on a board on 13/11/2026 (see Results below).

## The boot loader

Since 22/11/2026 the boot ROM holds a loader (`../../system/opc7sys_loader.s`), so one bitstream runs
any program: build and load it once,

    ./build_sys.sh loader
    openFPGALoader -b tangnano20k build/loader/tn20k_sys.fs      # add -f to keep it in flash

then send programs from the host with `../../system/sysload.py`, which resets the board into the
loader, zeroes the RAM, sends the image as checked records, runs it and shows its output:

    ../../system/sysrun.sh fact                                  # builds (and simulates) the image
    ../../system/sysload.py ../../system/build/fact/fact.hex     # about 6 s to load, then the output

`--stdin file` sends a program its input, `--expect file` checks its output (PASS or FAIL), and
`--terminal` hands over to an interactive terminal after the start. `../../system/sysboard.sh`
runs a list of programs (or every one sysrun.sh has built) that way and checks each one.

At the loader's `> ` prompt in a terminal (115200 baud), `?` lists its commands: `g [addr]` runs a
program (from 0x01000), `r addr [n]` reads memory, `z addr n` zeroes it, `c addr n` sums it, and
`:` lines are records. S1 resets into the loader at any time. So does a break on the UART line, but
the board's USB bridge (a BL616) doesn't pass on real breaks: sysload.py makes one by sending a zero
byte at 9600 baud, which holds the line low for 0.94 ms.

sysload.py zeroes the whole RAM first (1M words: about 1 s), as the emulator's memory starts at
zero. For the block RAM system (`BRAM=1`), give it `--ram-aw 14`: that RAM is 16K words, repeated
through the address space, and the BCPL start-up code places the heap (from 0xFEFFF down) and the
stack frames (from the global vector + 0x1000 up) for a much larger memory, so programs that need
much heap or stack fail there (see Results).

## SDRAM

The GW2AR-18 has a 64 Mbit SDRAM in the package, 2M x 32 bits (4 banks of 2048 rows of 256
columns), on internal pins that yosys, nextpnr and apicula know by their port names (`O_sdram_*`,
`IO_sdram_dq`): they need no constraints. `../../system/sdram_ctrl.v` drives it at 54 MHz, one word
an access: closed page (ACTIVATE, then READ or WRITE with auto precharge), CAS latency 2, a refresh
every 13 us. Its clock is the system clock inverted, from an ODDR in the clock pin's I/O cell
(`GOWIN` defined), so the SDRAM samples each command half a cycle after it is set, and the phase
doesn't depend on routing. The system (`../../system/opc7hsys.v` with `SDRAM` 1) puts all the RAM,
0x01000-0xFFFFF, in it: an access holds the CPU port's wait input high for about 6 cycles, the two
ports sharing the SDRAM. Without caches yet, programs run several times slower than from block RAM.

`sdram_test/` is the bring-up test: a tester that writes a pattern to all 2M words (the address, in
all 32 bits, inverted on odd passes), reads them back and reports a line a pass over the UART, with
each word checked as captured 2, 2.5, 3, 3.5 and 4 cycles after its READ. `sdram_test/build.sh`
builds it; `sdram_test_tb.v` simulates it with `../../system/sdram_model.v`, a model of the part
that checks the command timing.

Bring-up, 22/11/2026: with the clock as `~clk` through general routing, the data came back a cycle
later than the model gave (nextpnr couldn't use dedicated clock routing to the pin); the capture at
3 cycles was right in all of 25 passes (52M words), at 1 and 2 cycles wrong. With the ODDR clock,
captures at 2.5, 3, 3.5 and 4 cycles were all right in 18 passes (38M words) and at 2 cycles wrong:
the data is valid from at most 2.5 cycles after the READ, so the controller captures at 3 (CAP). The
later captures look right partly because nothing else drives the bus after a read. The model's clock
is delayed 8 ns in the testbenches (`T_CLK`) to put its window in the same place.

## First hardware test: hello and echo

Once on the Linux machine:

    sudo usermod -aG dialout $USER      # then log out and in: the serial port needs the dialout group

openFPGALoader's udev rules are already installed. In a VM, connect the board's USB device to the guest.

1. Find the board: `openFPGALoader --scan-usb` and `ls /dev/ttyUSB*`. The USB bridge shows two
   serial ports: the first is the JTAG channel (openFPGALoader takes it over while loading), the
   second (`/dev/ttyUSB1`) is the UART.
2. Open a terminal on it and leave it running (Ctrl-] quits):

       python3 -m serial.tools.miniterm --eol LF /dev/ttyUSB1 115200

3. In another shell, load the hello bitstream into the FPGA's SRAM (it is lost at power off; add `-f` to
   write the flash instead):

       openFPGALoader -b tangnano20k build/hello/tn20k_sys.fs

   The program runs at once, probably before the terminal sees it, so press S1: each press prints
   `Hello World!` again, and LED5 lights when it has finished. (With the boot loader, since
   22/11/2026, the bitstream starts at the loader's prompt instead: type `g` to run the program,
   and S1 returns to the prompt.)
4. Load `build/echo/tn20k_sys.fs` the same way and press S1: it prints a banner and echoes what you
   type, with Return as a new line, until you type `.`; then it prints `Bye` and LED5 lights.

A reset does not reload the RAM, so the program runs again from the RAM it left;
`SIMARGS=+resets=2 ../../system/sysrun.sh hello` checks that in simulation (both programs pass).

| What you see | Likely cause |
|---|---|
| LED5 does not light | clock, PLL or reset: the CPU is not running the program |
| LED5 lights but no text | UART pins (try 69 and 70 swapped in `tn20k_sys.cst`) or the wrong serial port |
| Garbled text | baud rate: the UART divides 54 MHz by 469 (115139 baud) |
| Text but echo ignores typing | the RX pin (70) |

## Results

13/11/2026, both bitstreams built from commit 05983a4 (opc7hpcpu with mulstep and divstep, the
current syslib) on a Tang Nano 20K, its USB bridge reporting itself as a Sipeed "USB Debugger"
(FT2232, 0403:6010), through a USB hub to a Linux VM:

- JTAG: openFPGALoader finds the GW2A(R)-18(C), idcode 0x81b, at 6 MHz.
- hello: printed `Hello World!` straight after loading; each press of S1 printed it again and LED5
  lit. That checks the PLL clock, the UART's TX pin (69) and baud rate, S1 (88) and the halt LED.
- echo: after a reload, the banner, then `a`, `b`, `c` echoed as they were sent (about 0.15 s each,
  sent by a script), Return as a new line and `.` as `Bye`. That checks the RX pin (70) and the
  receive path (`rdch` through `__sys_rdch`).
- Timing: the routed design meets 54 MHz with room to spare (85 MHz in nextpnr; the first, lower
  figure in build_sys.sh's output is the estimate before routing).

Notes:
- The board's flash held a LiteX demo SoC: opening the port before loading showed its boot messages
  and `litex>` prompt. Loading to SRAM leaves the flash alone, so the demo returns at power off.
- Two programs reading the port at once (a terminal and a logger) each get some of the bytes.
- Typing in minicom gave no echo, though the same characters sent by a script were echoed, so
  python3 -m serial.tools.miniterm (step 2) is the terminal to use.

### The boot loader, 22/11/2026

The loader bitstream (`build_sys.sh loader`, 87 MHz routed against 54 MHz) on the same board, programs
sent by sysload.py and checked against the emulator's output by sysboard.sh:

- Loading: about 5.5 s for hello's 3175 words (records of 32 words, each echoed and acknowledged,
  then the sum of the whole range checked); a run again, by the zero byte at 9600 baud, needs no S1.
- 37 of the 48 programs tried pass, among them apfel, des, epr163, fft16, mrsort, randtest and echo
  (its input sent through the loader).
- The other 11 need more memory than 16K words gives them with the BCPL start-up's layout: eval, ex7,
  enig, enigma-m3, hornsat, Leval and the sorts heapsort, heapqsort, mrsort2, nqsort and pesort.
  They print nothing, stop early, or start again when their stack frames run into the ROM or the
  heap lands on them. In simulation, with 1M words, all of them pass.
- aes128, aes256 and reedsolomon failed at first, reading words they never set (in aes, a vector
  left by the previous program turned tracing on): sysload.py now zeroes all of the RAM before
  loading, and all three pass.

### The SDRAM system, 22/11/2026

The loader bitstream with the RAM in SDRAM (8 block RAMs, for the ROM; 81 MHz routed against 54 MHz):

- 28 of the 48 programs run (sysboard.sh, then stopped), and all 28 pass. Among them are eval, ex7,
  enig, enigma-m3, heapsort and heapqsort, which need more than the block RAM system's 16K words,
  and aes128 and aes256. heapqsort runs silently for over 15 s while it sorts (110 s in all), so
  sysboard.sh now waits 30 s of quiet before it ends a run.
- In simulation (`SDRAM=1 ../../system/sysrun.sh`), with the SDRAM model: hello, fact, writefmt,
  cmptest and echo; hello loaded through the loader (`LOAD=1`); and a break during fact followed by a
  correct second run. The model reported no timing errors.

### The SDRAM at half the CPU's clock, 23/11/2026

The controller runs on the system clock with a clock enable: `RATIO` 2 puts the SDRAM at half the
CPU's clock, in one clock domain, its timing worked out from the clock (`CLK_KHZ`). The SDRAM clock
then comes from the ODDR as a pattern, its rising edge `SCLK_PH` half system cycles after each
command is set (default `RATIO`: the inverted clock's phase). `MHZ` (54, 81, 94.5, 99, 108) and
`RATIO` choose the build in `build_sys.sh` and `sdram_test/build.sh`.

- The bring-up test at 108 MHz, ratio 2 (the SDRAM at 54): 107 passes over all 2M words, no errors
  at 2.5, 3, 3.5 and 4 SDRAM cycles, errors at 2: the same window as at 54 MHz, ratio 1. It routes
  at 153 MHz (its report printer is pipelined).
- The system at 108 MHz, ratio 2 routes at 85 MHz, so it fails timing: that is the CPU's limit
  (yosys and nextpnr don't work harder for a harder target: at 54 MHz it routed at 87-89 MHz).
- So the default is now 81 MHz (27 x 3; 80 can't be made from 27 within the PLL's limits) with the
  SDRAM at 40.5: the system routes at 86 MHz. The UART divider is 703 (115200 baud within 0.02%).
- The window at 40.5 MHz (about 60 passes over all 2M words each): wrong at 1 and 1.5 SDRAM cycles
  after the READ, right at 2, 2.5, 3, 3.5 and 4. So the data is valid from 37-49 ns after the READ
  (at 54 MHz, 37-46 ns: the delay is fixed in ns). The SDRAM holds it until at least about 67 ns
  (tOH after its next edge, with the clock delay). The capture is at 2.5 cycles (62 ns, CAP_T 5): a
  capture at 3 (74 ns) may only work because the bus keeps its last value. The same reasoning says
  2.5 cycles would also be the better point at 54 MHz, but with ratio 1 that needs a capture on
  clk's falling edge, so 54 MHz keeps 3. build_sys.sh takes the capture from its table (sdram_cap)
  and refuses a clock with no measured capture unless CAP_T is given.
- On the board at 81 MHz (40.5 MHz SDRAM, capture 2.5): 30 programs through the loader, all passing
  (the run was then stopped), heapqsort, eval, ex7, enig and heapsort among them.
- In simulation at both ratios, and at 81 MHz: hello, fact, cmptest and echo, with no model errors. The 54 MHz
  system on the board after the change: hello, fact, eval, heapsort and aes128 pass.
