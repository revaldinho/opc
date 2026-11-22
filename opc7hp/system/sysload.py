#!/usr/bin/env python3
'''
sysload.py - load a program into the OPC7 system (opc7hsys.v) through its boot loader
(opc7sys_loader.s) over the UART, run it, and show or check its output.

  sysload.py prog.hex [options]

prog.hex is the program's opc7asm.py image (e.g. build/<prog>/<prog>.hex from sysrun.sh). Its words
from 0x01000 up are sent; the ROM part is the loader's. The steps:
  1. a break on the line, which resets the system into the loader (unless --no-reset; S1 also does).
     The Tang Nano 20K's USB bridge (a BL616) doesn't pass on a real break, so the break is made by
     sending a zero byte at 9600 baud: the line is low for about 0.94 ms, over 100 bit times at
     115200, then the port goes back to its speed and a CR brings up a fresh prompt
  2. z: zero the RAM from 0x01000 to its end (--ram-aw), as the emulator's memory starts at zero:
     the image leaves out blocks of zeros, and programs may read memory they never set
  3. the image as records, each checked by the loader (sent again once if it fails)
  4. c: the sum of the range, compared with the image's
  5. g: run, then show the program's output (CR dropped) until it has been quiet for --idle
     seconds (or --timeout in all), or with --terminal hand over to an interactive terminal

Options:
  --port P        serial port (default /dev/ttyUSB1, the Tang Nano 20K's UART)
  --baud B        default 115200
  --ram-aw N      the system's RAM is 2**N words (default 20: the Tang Nano 20K's SDRAM system; 14
                  for its block RAM system, built with BRAM=1): an image that
                  doesn't fit between 0x01000 and the RAM's end is refused, as the RAM repeats
                  through the address space
  --no-reset      no break: the loader must already be at its prompt
  --stdin F       send F's bytes to the program once it is running (a few ms apart)
  --expect F      compare the output with F (CR dropped from both): PASS or FAIL, exit status 0 or 1
  --out F         also write the output to F
  --idle S        seconds of quiet that end the run (default 3)
  --timeout S     longest run (default 600)
  --terminal      after g, an interactive terminal (Ctrl-] quits) instead of capturing
  --text          no port: write the commands steps 2-5 would send (CR-terminated lines) to stdout,
                  as sysrun.sh does to test the loader in simulation; the expected sum goes to stderr
'''
import sys, time

PROMPT = b'> '
WORDS_PER_RECORD = 32

def read_image(f):
    '''{address: word} for the non-zero words of a $readmemh image, from 0x01000 up'''
    words, adr = {}, 0
    for x in open(f).read().split():
        if x[0] == '@':
            adr = int(x[1:], 16)
            continue
        w = int(x, 16) & 0xFFFFFFFF
        if w and adr >= 0x1000:
            words[adr] = w
        adr += 1
    return words

def commands(words, ram_aw):
    '''the loader commands for an image: [lines], (range start, length, sum)'''
    if not words:
        sys.exit('sysload.py: no words from 0x01000 up in the image')
    lo, hi = 0x1000, max(words) + 1
    lines = ['z %05x %x' % (lo, (1 << ram_aw) - lo)]      # all the RAM above the ROM
    adrs = sorted(words)
    i = 0
    while i < len(adrs):                           # records of up to 32 consecutive non-zero words
        start, ws = adrs[i], []
        while i < len(adrs) and adrs[i] == start + len(ws) and len(ws) < WORDS_PER_RECORD:
            ws.append(words[adrs[i]])
            i += 1
        chk = -(start + len(ws) + sum(ws)) & 0xFFFFFFFF
        lines.append(':%05X%02X%s%08X' % (start, len(ws), ''.join('%08X' % w for w in ws), chk))
    total = sum(words.values()) & 0xFFFFFFFF
    lines.append('c %05x %x' % (lo, hi - lo))
    return lines, (lo, hi - lo, total)

def main():
    args = sys.argv[1:]
    if not args or args[0].startswith('-'):
        sys.exit(__doc__)
    opt = {'--port': '/dev/ttyUSB1', '--baud': '115200', '--ram-aw': '20', '--stdin': None, '--expect': None, '--out': None,
           '--idle': '3', '--timeout': '600'}
    flags = set()
    hexf, rest = args[0], args[1:]
    while rest:
        a = rest.pop(0)
        if a in ('--no-reset', '--terminal', '--text'):
            flags.add(a)
        elif a in opt:
            opt[a] = rest.pop(0)
        else:
            sys.exit('sysload.py: unknown option %s' % a)
    lines, (lo, n, total) = commands(read_image(hexf), int(opt['--ram-aw']))
    if lo + n > 1 << int(opt['--ram-aw']):
        sys.exit('sysload.py: the image ends at 0x%05x, beyond a %d word RAM' % (lo + n - 1, 1 << int(opt['--ram-aw'])))

    if '--text' in flags:
        sys.stdout.write(''.join(l + '\r' for l in lines) + 'g\r')
        sys.stderr.write('%08X\n' % total)
        return

    import serial
    s = None
    pending = bytearray()                          # read but not yet used

    def read_until(marker, secs):
        '''bytes read up to and including marker (anything after it is kept), or None after secs'''
        nonlocal pending
        buf, t = pending, time.time() + secs
        pending = bytearray()
        while True:
            i = buf.find(marker)
            if i >= 0:
                pending = buf[i + len(marker):]
                return bytes(buf[:i + len(marker)])
            if time.time() >= t:
                return None
            buf += s.read(256)

    def open_loader():
        nonlocal s
        for attempt in range(3):                   # a VM's USB passthrough sometimes opens a port dead
            if s:
                s.close()
            s = serial.Serial(opt['--port'], int(opt['--baud']), timeout=0.05)
            s.reset_input_buffer()
            pending.clear()
            if '--no-reset' not in flags:          # a break: a zero byte at 9600 baud (see above)
                s.baudrate = 9600
                s.write(b'\0')
                s.flush()
                time.sleep(0.02)
                s.baudrate = int(opt['--baud'])
                time.sleep(0.1)                    # the banner, sent while the port was at 9600
                s.reset_input_buffer()
            s.write(b'\r')
            got = read_until(PROMPT, 2)
            if got is not None:
                return
        sys.exit('sysload.py: no loader prompt on %s (is the loader bitstream loaded? try S1)' % opt['--port'])

    open_loader()
    t0 = time.time()
    for k, line in enumerate(lines):
        for attempt in (1, 2):
            s.write(line.encode() + b'\r')
            got = read_until(PROMPT, 5)
            if got is None:
                sys.exit('sysload.py: no prompt after %r' % line[:40])
            if b'?' not in got:
                break
            if attempt == 2:
                sys.exit('sysload.py: the loader rejected %r twice' % line[:40])
        if line.startswith('c '):
            reply = got.decode(errors='replace').split()
            sums = [w for w in reply if len(w) == 8]
            if not sums or int(sums[-1], 16) != total:
                sys.exit('sysload.py: sum of 0x%05x-0x%05x is %s, the image\'s %08X' %
                         (lo, lo + n - 1, sums[-1] if sums else '?', total))
        if sys.stderr.isatty():
            sys.stderr.write('\rsysload.py: %d of %d' % (k + 1, len(lines)))
    sys.stderr.write('%ssysload.py: %d words in 0x%05x-0x%05x loaded and checked in %.1f s\n' %
                     ('\n' if sys.stderr.isatty() else '', len(read_image(hexf)), lo, lo + n - 1, time.time() - t0))

    s.write(b'g\r')
    read_until(b'\n', 2)                           # the echo of g
    if '--terminal' in flags:
        from serial.tools import miniterm
        term = miniterm.Miniterm(s, echo=False, eol='lf')
        term.exit_character = chr(0x1d)
        term.set_rx_encoding('utf-8')
        term.set_tx_encoding('utf-8')
        sys.stderr.write('--- running: Ctrl-] quits ---\n')
        term.start()
        term.join(True)
        return
    stdin = open(opt['--stdin'], 'rb').read() if opt['--stdin'] else b''
    out = bytearray()
    if pending:                                    # output that came with the echo of g
        b = bytes(pending).replace(b'\r', b'')
        out += b
        if not opt['--expect'] and not opt['--out']:
            sys.stdout.write(b.decode(errors='replace'))
    idle, end = float(opt['--idle']), time.time() + float(opt['--timeout'])
    last = time.time()
    while time.time() < end and time.time() - last < idle:
        if stdin:
            s.write(stdin[:1])
            stdin = stdin[1:]
        b = s.read(256)
        if b:
            b = b.replace(b'\r', b'')
            out += b
            if not opt['--expect'] and not opt['--out']:
                sys.stdout.write(b.decode(errors='replace'))
                sys.stdout.flush()
            last = time.time()
        elif stdin:
            last = time.time()                     # still sending: not idle
    s.close()
    if opt['--out']:
        open(opt['--out'], 'wb').write(out)
    if opt['--expect']:
        exp = open(opt['--expect'], 'rb').read().replace(b'\r', b'')
        if bytes(out) == exp:
            print('PASS %s: output identical to %s' % (hexf, opt['--expect']))
        else:
            print('FAIL %s: output differs from %s (%d bytes against %d)' % (hexf, opt['--expect'], len(out), len(exp)))
            sys.exit(1)

main()
