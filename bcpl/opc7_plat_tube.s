        # opc7_plat_tube.s - the platform part of the OPC7 syslib (opc7_syslib.s) for the BBC Tube
        # (PiTubeDirect) and the emulator: the MOS calls of opc7_rom.s (or the Tube ROM). Moved from
        # opc7_syslib.s 27/11/2026, unchanged but for the jumps to oswrch and osrdch. See opc7_syslib.s
        # for what each routine does and the registers it may change.

        # BBC Tube Environment
__osword_pblk:
        WORD    0x00, 0x00           # Reserve 8 bytes for OSWORD calls

__plat_wrch:
        lmov    pc, oswrch           # its RTS returns to the caller

        # __plat_exit: the program's end: the halt that stops the emulator and simulations
__plat_exit:
        halt    r0, r0, 0x0999
        mov     pc, r13
__plat_rdch:
        lmov    pc, osrdch           # (the Tube ROM's osrdch uses r12 as a temporary)

        # __plat_cputime: OSWORD 1 (GETTIME), 100ths of a second, in ms
__plat_cputime:
        PUSH    (r13)
        mov     r1, r0, 1         # OSWORD call 1 = GETTIME
        lmov    r2, __osword_pblk # r2 points at memory for return data
        JSR     (OSWORD)          # get time in first word of __osword_pblk in 100ths of s
        lld     r1, __osword_pblk # get value in r1
        CLC     ()
        rol     r1,r1             # multiply by 10 to get 1000ths
        rol     r2,r1
        rol     r2,r2
        add     r1,r2
        pl.add  r1,r0,1           # Round up R1 if remainder >=5
        POP     (r13)
        RTS     ()

        # __plat_id: the host type from OSBYTE 0, plus 32
        # On return from OSBYTE on a BBC system,  R2=host/OS type:
        #    0 Electron                   8 UNIX or UNIX-type system
        #    1 BBC                        9 6809/6309 system with "dir/file.ext"
        #    2 BBC B+                    17 6809/6309 system with "dir.file/ext"
        #    3 Master 128
        #    4 Master ET                 28 Commodore 64/128
        #    5 Master Compact            29 Texas Instruments calculator
        #    6 Arthur or RISC OS         30 Amstrad CPC
        #    7 Springboard               31 Sinclair ZX Spectrum
        #    32+ IBM PC-type system (DOS, Windows, etc.)
        #
        # ... but on a non-BBC system the returned value in R2 is unchanged
        #
        # Need to add 32 to each of these to avoid already allocated BCPL
        # platform IDs
        # ------------------------------------------------------------
__plat_id:
        PUSH    (r13)
        mov     r1, r0            # OSBYTE call 0
        mov     r2, r0, 0x00FF    # Dummy value in R2
        JSR     (OSBYTE)          # (OSBYTE trashes r12)
        mov     r1, r2            # transfer return value into r1
        cmp     r1, r0, 0x00FF    # is it the dummy value taken in ?
        nz.add  r1, r0, 0x0020    # if not then add 32 to get the BCPL ID
        POP     (r13)
        RTS     ()
