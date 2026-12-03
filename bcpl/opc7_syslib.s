
        # opc7_syslib.s - the OPC7 syslib: sys() and the runtime routines that sial2opc.py's code and
        # bcplcgopc7.b's call. What depends on the platform is in a second file, given to sial2opc.py
        # after this one (-s opc7_syslib.s -s opc7_plat_<platform>.s): opc7_plat_tube.s for the BBC Tube
        # (PiTubeDirect) and the emulator, with opc7_rom.s; the OPC7 system has its own. It defines:
        #
        #   __plat_wrch     write the character in r1
        #   __plat_rdch     read a character into r1, waiting for one
        #   __plat_cputime  r1 := milliseconds since some start (sys(Sys_cputime); Sys_delay waits on it)
        #   __plat_id       r1 := the platform's number (sys(Sys_platform))
        #   __plat_exit     the program's end, from sial2opc.py's start-up (__sys_exit, also reached by
        #                   sys(Sys_quit)): halt (simulations, the emulator, a program run by a loader),
        #                   or return, so that the start-up returns to whatever called the program (a
        #                   CLI), which gets its registers back as they were (03/12/2026)
        #
        # Each is called with JSR (link r13) and returns with RTS. __plat_wrch may change r1, r2, r12
        # and the flags; __plat_exit r2-r13 (the start-up restores them) and the flags; the others r2,
        # r3, r12 and the flags. Everything else is kept.
        # (Split from the Tube's syslib 27/11/2026.)
        #
        # Standard global variables (see libhdr.h) offset from the global pointer
        #
        EQU     rootnode,            9  
        EQU	result2,            10
        EQU	returncode,         11
        EQU	cis,                12
        EQU	cos,                13
        # --------------------------------------------------------------
        #
        # __pbyt,__xpbyt,__gbyt, __xgbyt
        #
        # Routines for getting and putting bytes to support string operations.
        # Each splits the byte address into word and byte number, then jumps
        # through a table on the byte number (no compare chain).
        # Uses r5,r6 temporary variables as workspace but preserves all other
        # registers, setting r1 to new data with get byte instructions. Maybe
        # no need strictly to preserve SIAL accumulator C (r3) but this is
        # preserved now anyway.
        #
        # Entry:
        #       r1    SIAL reg A
        #       r2    SIAL reg B
        #       r3    SIAL reg C - for put operations only
        #       r13   holds return address
        #       r14   is global stack pointer
        # Exit
        #       r4,5,6,7  used as workspace registers and trashed
        #       r1    SIAL reg A holds 16 bit result for reads else preserved
        #       r2    SIAL reg B preserved
        #       r3    SIAL reg C trashed
        #       all other registers preserved (inc. r2)
        # --------------------------------------------------------------
__pbyt:                            # pbyt   b % a := c
        asr     r6,r1              # word offset into r6
        mov     r7,r1              # byte offset into r7
        asr     r6,r6
        and     r7,r0,0x03         # byte number 0-3
        add     r6,r2              # add word offset to base pointer
        add     r7,r7
        add     r7,r7              # x4: the table entries are 4 words
        add     r7,pc,pbyt_tab - PC
        ld      r5,r6              # read word
        mov     pc,r7              # jump to the entry for the byte

__xpbyt:                           # xpbyt  a % b := c
        asr     r6,r2              # word offset into r6
        mov     r7,r2              # byte offset into r7
        asr     r6,r6
        and     r7,r0,0x03
        add     r6,r1              # add word offset to base pointer
        add     r7,r7
        add     r7,r7
        add     r7,pc,pbyt_tab - PC
        ld      r5,r6
        mov     pc,r7

        # Jump table on the byte number, 4 words an entry: put the bottom byte of
        # C into the byte's place in r4, clear that byte of the word, merge
pbyt_tab:
        bperm   r4,r3,0x4440       # byte 0
        bperm   r5,r5,0x3214
        or      r5,r4
        mov     pc,pc,finish_pbyt - PC
        bperm   r4,r3,0x4404       # byte 1
        bperm   r5,r5,0x3240
        or      r5,r4
        mov     pc,pc,finish_pbyt - PC
        bperm   r4,r3,0x4044       # byte 2
        bperm   r5,r5,0x3410
        or      r5,r4
        mov     pc,pc,finish_pbyt - PC
        bperm   r4,r3,0x0444       # byte 3
        bperm   r5,r5,0x4210
        or      r5,r4
finish_pbyt:
        sto     r5,r6              # write back to memory
        RTS     ()

__gbyt:                            # gbyt  a:= b % a
        asr     r6,r1              # word offset into r6
        mov     r7,r1              # byte offset into r7
        asr     r6,r6
        and     r7,r0,0x03         # byte number 0-3
        add     r6,r2              # add word offset to base pointer
        add     r7,r7              # x2: the table entries are 2 words
        add     r7,pc,gbyt_tab - PC
        ld      r5,r6              # read word
        mov     pc,r7              # jump to the entry for the byte

__xgbyt:                           # xgbyt a:= a % b
        asr     r6,r2
        mov     r7,r2
        asr     r6,r6
        and     r7,r0,0x03
        add     r6,r1
        add     r7,r7
        add     r7,pc,gbyt_tab - PC
        ld      r5,r6
        mov     pc,r7

        # Jump table on the byte number, 2 words an entry: the byte, others zero
gbyt_tab:
        bperm   r1,r5,0x4440       # byte 0
        RTS     ()
        bperm   r1,r5,0x4441       # byte 1
        RTS     ()
        bperm   r1,r5,0x4442       # byte 2
        RTS     ()
        bperm   r1,r5,0x4443       # byte 3
        RTS     ()

        # -----------------------------------------------------------------
        # Sys_muldiv()
        #
        # sys( Sys_muldiv, A, B, C, D ): (Q,R) = (A * B) / C, the product to
        # 64 bits; result2 := R. If C = 0, the product is divided by 2^16 (D
        # = 0, 16.16 fixed point), 2^20 (D = 1) or 2^24 (D = 2 or more).
        # BCPL's muldiv(a, b, c) is sys(Sys_muldiv, a, b, c, 0).
        #
        # Signs: Q is negative if A, B and C's signs make it so (Sa ^ Sb ^ Sc),
        # R takes the product's sign (Sa ^ Sb):
        #
        # A B C    Q R
        # + + +    + +
        # + + -    - +
        # + - +    - -
        # + - -    + -
        # - + +    - -
        # - + -    + -
        # - - +    + +
        # - - -    - +
        #
        # Entry (from __sys; bcplcgopc7.b's code at __sysr_muldiv, from __sys_regargs)
        # - A-D in the frame: P!4-P!7 (r11), A in r4 as well
        # - R13 holds return address (to clean up stack in main sys fn)
        #
        # Exit
        # - R1 quotient, result2 the remainder (R2 as well, then restored)
        # - R2, R3 (the SIAL accumulators B and C) preserved; r4-r8 trashed,
        #   which sys() allows (bcplcgopc7.b's register variables, r5-r8,
        #   are saved by __sys_regargs); r9 and r10 kept
        #
        # One routine since 01/12/2026, with mulstep and divstep (it was
        # __Sys_muldiv, __muldiv for the signs and __umuldiv, each saving
        # registers, with a shift-and-add multiply and a four-instruction
        # divide: in git, 426ee40). The magnitudes are multiplied from their
        # 16-bit halves, Al*Bl + (Bh*Al + Ah*Bl) << 16 + Ah*Bh << 32: each
        # partial product fits 32 bits, so mulstep forms it exactly
        # (umd_m16), the high halves (usually the small ones) the multipliers.
        # The division by |C| is restoring, 2 instructions a quotient bit
        # (rol, divstep), as in udiv32; the quotient fits 32 bits only if the
        # product's high word is less than |C|. The signs are put on at the
        # end, from A, B and C in the frame.
        #
        # Registers: r1 |A|, r2 |B| (during the multiply), r5 the product's
        # low word, r6 its high word; umd_m16's link r7, multiplier r8,
        # multiplicand r3, product r4. Then r2:r1 the product, r3 |C|, r4 D.
        # -----------------------------------------------------------------
__Sys_muldiv:                 # from __sys (the SIAL route's sys())
        PUSH    (r13)
        PUSH    (r3)          # the caller's SIAL C and B
        PUSH    (r2)
        ljsr    r13,umd_core
        POP     (r2)
        POP     (r3)
        POP     (r13)
        RTS     ()            # return via sys function

        # __sysr_muldiv: sys(Sys_muldiv...) from bcplcgopc7.b's code, straight from __sys_regargs
        # (02/12/2026): r11 the new P, A and B in r2 and r3, C and D in the frame (P!6, P!7). A and
        # B go to P!4 and P!5 as umd_core expects; r13 and the register variables r5-r8, which
        # umd_core changes, are kept in the frame (P!1, P!8-P!11: sys() has at most five
        # arguments, P!3-P!7), not on the stack through __sys. Then the return of a compiled
        # function: r11 back to the old P.
__sysr_muldiv:
        sto     r13,r11,1
        sto     r2,r11,4
        sto     r3,r11,5
        sto     r5,r11,8
        sto     r6,r11,9
        sto     r7,r11,10
        sto     r8,r11,11
        mov     r4,r2         # A, as __sys gives it
        ljsr    r13,umd_core
        ld      r5,r11,8
        ld      r6,r11,9
        ld      r7,r11,10
        ld      r8,r11,11
        ld      r13,r11,1
        ld      r11,r11
        mov     pc,r13

        # umd_core (link r13): the work, with A-D at P!4-P!7 and A in r4; r1 Q, r2 R and result2 R;
        # r3-r8 changed (r9 and r10 kept)
umd_core:
        mov     r1,r4         # |A|
        mi.not  r1,r1,-1
        ld      r2,r11,5      # |B|
        mi.not  r2,r2,-1
        bperm   r8,r1,0x4410  # Al * Bl
        bperm   r3,r2,0x4410
        ljsr    r7,umd_m16
        mov     r5,r4         # low word := Al*Bl
        bperm   r8,r1,0x4432  # Ah * Bh
        bperm   r3,r2,0x4432
        ljsr    r7,umd_m16
        mov     r6,r4         # high word := Ah*Bh
        mov     r8,r3         # Bh * Al
        bperm   r3,r1,0x4410
        ljsr    r7,umd_m16
        bperm   r8,r4,0x1044  # its low half, << 16, into the low word
        bperm   r4,r4,0x4432  # its high half into the high word, with the carry
        add     r5,r8
        c.add   r6,r0,1
        add     r6,r4
        bperm   r8,r1,0x4432  # Ah * Bl
        bperm   r3,r2,0x4410
        ljsr    r7,umd_m16
        bperm   r8,r4,0x1044
        bperm   r4,r4,0x4432
        add     r5,r8
        c.add   r6,r0,1
        add     r6,r4
        mov     r1,r5         # the product, high:low in r2:r1, for the division
        mov     r2,r6
        ld      r3,r11,6      # |C|
        mi.not  r3,r3,-1
        z.lmov  pc,umd_pow2   # C = 0: by a power of 2
        mov     r4,r0,4       # 4 bytes of quotient bits
        add     r0,r0         # C := 0, which the first rol of the low word takes in
umd_l1: rol     r1,r1         # quotient bit in from C, the low word's next bit out to C
        divstep r2,r3         # R := 2R + C, less |C| if >= |C|; C := the quotient bit
        rol     r1,r1
        divstep r2,r3
        rol     r1,r1
        divstep r2,r3
        rol     r1,r1
        divstep r2,r3
        rol     r1,r1
        divstep r2,r3
        rol     r1,r1
        divstep r2,r3
        rol     r1,r1
        divstep r2,r3
        rol     r1,r1
        divstep r2,r3
        mov     r4,r4,-1      # next byte (mov keeps C)
        nz.lmov pc,umd_l1
        rol     r1,r1         # the last quotient bit
umd_sign:                     # the signs, from A, B and C in the frame
        ld      r4,r11,4
        ld      r5,r11,5
        xor     r4,r5         # Sa ^ Sb: the remainder's
        mi.not  r2,r2,-1
        ld      r5,r11,6
        xor     r4,r5         # Sa ^ Sb ^ Sc: the quotient's
        mi.not  r1,r1,-1
        sto     r2,r12,result2
        mov     pc,r13

        # C = 0: the product divided by 2^16, 2^20 or 2^24, by D
umd_pow2:
        ld      r4,r11,7      # D
        PUSH    (r1)          # save low word before calculating quotient
        cmp    r4,r0,2        # Is d < 2 ?
        mi.lmov pc, umd_d2p1620  # Yes, then choose 16 or 20 bit division
umd_d2p24:
        bperm  r1,r1,0x4443   # No, then 24 bit shift clearing upper bits in r1
        bperm  r2,r2,0x2104   # prepare upper bits from r2 and in r2
        or     r1,r2          # Merge together to complete the shift in r1
        POP    (r2)           # restore original remainder into2
        not    r4,r0          # Build 24 bit mask in r4
        movt   r4,r0,0x00FF   #
        and    r2,r4          # Compute remainder mod 2^24
        lmov   pc,umd_sign    # exit via common point
umd_d2p1620:
        bperm  r1,r1,0x4432   # 16 bit right shift LSW
        movt   r1,r2          # put lower 16b of MSW into LSW
        cmp    r4,r0          # is 'd'==0 ?
        z.lmov pc,umd_rem16    # Yes, then quotient is done so compute 16b remainder
        bperm  r2,r2,0x4432   # No, then finish 20b shift with shift of MSW
        lsr    r2,r2          # and then in-line the remaining 4 bit shifts from MSW->LSW
        ror    r1,r1
        lsr    r2,r2
        ror    r1,r1
        lsr    r2,r2
        ror    r1,r1
        lsr    r2,r2
        ror    r1,r1
umd_rem20:
        not    r4,r0          # Compute remainder mod 2^20 ; get 0xF_FFFF mask in r4
        movt   r4,r0,0x000F
        POP    (r2)           # Get original remainder
        and    r2,r4          # Computer remainder mod 2^20
        lmov   pc,umd_sign    # exit via common point
umd_rem16:
        POP    (r2)           # Compute remainder mod 2^16
        bperm  r2,r2,0x4410   # Mask off lower 16 bits
        lmov   pc,umd_sign    # exit via common point

        # umd_m16 (link r7): r4 := r8 * r3, both at most 16 bits; r8 trashed.
        # The multiplier goes to the top of r8, then add r8,r8 puts its next
        # bit in C and mulstep does P := 2P + (C ? r3 : 0): 16 steps, or 8 if
        # its top byte is zero, or none if it is zero.
umd_m16:
        bperm   r8,r8,0x1044  # r8 << 16: Z if the multiplier is zero
        z.mov   r4,r0
        z.mov   pc,r7
        bperm   r4,r8,0x4443  # its top byte: Z if zero
        nz.lmov pc,umd_m16a
        bperm   r8,r8,0x2104  # skip it: r8 << 8
        mov     r4,r0
        lmov    pc,umd_m16b
umd_m16a:
        mov     r4,r0
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
umd_m16b:
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        add     r8,r8
        mulstep r4,r3
        mov     pc,r7

        # -----------------------------------------------------------------
        #
        # udiv32 
        #
        # Unsigned divide of N by D, the core of __div, __xdiv, __mod and
        # __xmod below (rewritten 25/10/2026)
        #
        # Entry
        # - R1 holds N
        # - R8 holds D, at most 2**31 (the wrappers pass absolute values)
        # - R7 holds return address
        #
        # Exit
        # - R1 holds Quotient
        # - R5 holds Remainder
        # - R4 used as workspace and trashed
        # - all other registers preserved
        #
        # D = 0 gives quotient 0 and remainder N (natively it is an error).
        #
        # Leading zero bytes of N are skipped (most dividends in BCPL programs
        # fit in 16 bits), so the bits left are a multiple of 8 and the loop
        # does a byte per pass. Each bit takes 2 instructions (divstep, added
        # 13/11/2026): rol of N brings the previous quotient bit in from C and
        # sends N's next bit out to C, and divstep shifts it into R, subtracts
        # D if R is then >= D and leaves C = 1 if it did. The counter is
        # decremented with mov, which keeps C. The four-instruction version of
        # each step (rol R; cmp R,D; c.sub R,D) is in archive/opc7_syslib_generic.s.
        # ------------------------------------------------------------------
udiv32:
        cmp     r8,r0
        z.lmov  pc,udiv_z      # divide by zero
        mov     r1,r1
        z.lmov  pc,udiv_q      # N = 0 gives quotient and remainder 0
        lmov    r4,4           # bytes of N to do
udiv_0:
        bperm   r5,r1,0x4443   # top byte of N into R5, Z set if it is zero
        nz.lmov pc,udiv_s      # top byte not zero: do the bit loop
        bperm   r1,r1,0x2104   # N := N << 8
        mov     r4,r4,-1       # one byte fewer (N != 0, so the counter stays > 0)
        lmov    pc,udiv_0
udiv_s:
        mov     r5,r0          # R := 0
        add     r0,r0          # C := 0, which the first rol of N takes in
udiv_1:
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r5,r8          # R := 2R + C, less D if >= D; C := the quotient bit
        rol     r1,r1
        divstep r5,r8
        rol     r1,r1
        divstep r5,r8
        rol     r1,r1
        divstep r5,r8
        rol     r1,r1
        divstep r5,r8
        rol     r1,r1
        divstep r5,r8
        rol     r1,r1
        divstep r5,r8
        rol     r1,r1
        divstep r5,r8
        mov     r4,r4,-1       # next byte (mov keeps C)
        nz.lmov pc,udiv_1
        rol     r1,r1          # the last quotient bit
        mov     pc,r7
udiv_q:
        mov     r5,r0
        mov     pc,r7
udiv_z:
        mov     r5,r1
        mov     r1,r0
        mov     pc,r7

        # -----------------------------------------------------------------
        #
        # __div, __xdiv, __mod, __xmod
        #
        # Signed divide and remainder for the SIAL operations of the same
        # names (rewritten 25/10/2026; on OPC7 sial2opc.py no longer swaps A
        # and B for div):
        #   __div    a := b / a       __mod    a := b MOD a
        #   __xdiv   a := a / b       __xmod   a := a MOD b
        # / truncates towards zero and MOD takes the sign of the dividend.
        #
        # Entry
        # - R1, R2 hold SIAL A and B
        # - R13 holds return address
        #
        # Exit
        # - R1 holds the result
        # - R4, R5, R6, R7, R8 used as workspace and trashed
        # - all other registers preserved, including B (R2) and C (R3)
        # -----------------------------------------------------------------
__div:  ## a := b / a
        mov     r6,r1
        xor     r6,r2          # sign of the quotient in R6
        mov     r8,r1
        mi.not  r8,r8,-1       # D := ABS a
        mov     r1,r2
        mi.not  r1,r1,-1       # N := ABS b
        ljsr    r7,udiv32
        mov     r6,r6
        mi.not  r1,r1,-1       # negate the quotient if the signs differ
        RTS     ()

__xdiv: ## a := a / b
        mov     r6,r1
        xor     r6,r2          # sign of the quotient in R6
        mov     r8,r2
        mi.not  r8,r8,-1       # D := ABS b
        mov     r1,r1
        mi.not  r1,r1,-1       # N := ABS a
        ljsr    r7,udiv32
        mov     r6,r6
        mi.not  r1,r1,-1       # negate the quotient if the signs differ
        RTS     ()

__mod:  ## a := b MOD a
        mov     r8,r1
        mi.not  r8,r8,-1       # D := ABS a
        mov     r1,r2
        mi.not  r1,r1,-1       # N := ABS b
        ljsr    r7,udiv32
        mov     r1,r5
        mov     r2,r2          # (R2 is still b)
        mi.not  r1,r1,-1       # the remainder takes the sign of b
        RTS     ()

__xmod: ## a := a MOD b
        mov     r6,r1          # sign of a in R6
        mi.not  r1,r1,-1       # N := ABS a
        mov     r8,r2
        mi.not  r8,r8,-1       # D := ABS b
        ljsr    r7,udiv32
        mov     r1,r5
        mov     r6,r6
        mi.not  r1,r1,-1       # the remainder takes the sign of a
        RTS     ()

        # -----------------------------------------------------------------
        #
        # __mul
        #
        # a := b * a, the low 32 bits of the product (rewritten 27/10/2026,
        # and with mulstep 13/11/2026)
        #
        # Entry
        # - R1 holds a, R2 holds b
        # - R13 holds return address
        #
        # Exit
        # - R1 holds b * a
        # - R4, R5, R6 used as workspace and trashed
        # - all other registers preserved, including B (R2) and C (R3)
        # - no stack use
        #
        # The low 32 bits of a product are the same whether the operands are
        # taken as signed or unsigned, so only the multiplier needs its sign
        # handling: a*b = ABS a * -b when a < 0. Using ABS a lets small
        # negative multipliers skip leading zero bytes too. The multiplier M
        # is shifted left until its top byte is not zero (or 3 bytes have
        # gone), then the product P is formed from M's top bit down: add M,M
        # puts the next bit in C and mulstep does P := 2P + (C ? b : 0), 8 bits
        # to a block, entering the 4 blocks according to the bytes left. The
        # shift-and-add loop it replaced (no mulstep) is in
        # archive/opc7_syslib_generic.s.
__mul:                         # P r1, b r4, M r6, uses r5
        mov     r6,r1          # M := a, S from a
        mi.not  r6,r6,-1       # M := ABS a
        mov     r4,r2          # b
        mov     r1,r1          # S from a
        mi.not  r4,r4,-1       # a < 0: b := -b
        mov     r1,r0          # P := 0
        bperm   r5,r6,0x4443   # top byte of M: Z if zero
        nz.lmov pc,mul_32
        bperm   r6,r6,0x2104   # M := M << 8
        bperm   r5,r6,0x4443
        nz.lmov pc,mul_24
        bperm   r6,r6,0x2104
        bperm   r5,r6,0x4443
        nz.lmov pc,mul_16
        bperm   r6,r6,0x2104
        lmov    pc,mul_8
mul_32:
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
mul_24:
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
mul_16:
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
mul_8:
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        add     r6,r6
        mulstep r1,r4
        RTS     ()

        # -----------------------------------------------------------------
        # __mul4, __div4, __mod4, __gbyt4, __pbyt4
        #
        # For code from bcplcgopc7.b, which keeps register variables in r5-r8:
        # these change only r1-r4 (and use r14 within the call).
        #   __mul4   r1 := r2 * r1          uses r2-r4
        #   __div4   r1 := r2 / r1          uses r2-r4
        #   __mod4   r1 := r2 MOD r1        uses r2-r4
        #   __gbyt4  r1 := r2 % r1          uses r3, r4
        #   __pbyt4  r2 % r1 := r3          uses r1-r4
        # -----------------------------------------------------------------
__mul4:                        # as __mul: P r1, b r2, M r3, uses r4
        mov     r3,r1          # M := a, S from a
        mi.not  r3,r3,-1       # M := ABS a
        mov     r1,r1          # S from a
        mi.not  r2,r2,-1       # a < 0: b := -b (the product is then the same)
        mov     r1,r0          # P := 0
        bperm   r4,r3,0x4443   # top byte of M: Z if zero
        nz.lmov pc,mul4_32
        bperm   r3,r3,0x2104   # M := M << 8
        bperm   r4,r3,0x4443
        nz.lmov pc,mul4_24
        bperm   r3,r3,0x2104
        bperm   r4,r3,0x4443
        nz.lmov pc,mul4_16
        bperm   r3,r3,0x2104
        lmov    pc,mul4_8
mul4_32:
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
mul4_24:
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
mul4_16:
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
mul4_8:
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        add     r3,r3
        mulstep r1,r2
        RTS     ()

__div4:                        # r1 := r2 / r1
        PUSH    (r13)
        mov     r13,r1
        xor     r13,r2         # sign of the quotient in r13
        mov     r3,r1
        mov     r1,r2
        mi.not  r1,r1,-1       # N := ABS b
        mov     r2,r3
        mi.not  r2,r2,-1       # D := ABS a
        cmp     r2,r0
        z.lmov  pc,div4_z       # divide by zero
        mov     r1,r1
        z.lmov  pc,div4_q       # N = 0 gives quotient and remainder 0
        lmov    r4,4           # bytes of N to do
div4_0:
        bperm   r3,r1,0x4443   # top byte of N, Z set if it is zero
        nz.lmov pc,div4_s       # not zero: do the bit loop
        bperm   r1,r1,0x2104   # N := N << 8
        mov     r4,r4,-1       # one byte fewer (N != 0, so it stays > 0)
        lmov    pc,div4_0
div4_s:
        mov     r3,r0          # R := 0
        add     r0,r0          # C := 0, which the first rol of N takes in
div4_1:
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        mov     r4,r4,-1       # next byte (mov keeps C)
        nz.lmov pc,div4_1
        rol     r1,r1          # the last quotient bit
        lmov    pc,div4_e
div4_z:
        mov     r3,r1          # remainder N, quotient 0
        mov     r1,r0
        lmov    pc,div4_e
div4_q:
        mov     r3,r0
div4_e:
        mov     r13,r13
        mi.not  r1,r1,-1       # negate the quotient if the signs differ
        POP     (r13)
        RTS     ()

__mod4:                        # r1 := r2 MOD r1
        PUSH    (r13)
        mov     r13,r2         # sign of b in r13
        mov     r3,r1
        mov     r1,r2
        mi.not  r1,r1,-1       # N := ABS b
        mov     r2,r3
        mi.not  r2,r2,-1       # D := ABS a
        cmp     r2,r0
        z.lmov  pc,mod4_z       # divide by zero
        mov     r1,r1
        z.lmov  pc,mod4_q       # N = 0 gives quotient and remainder 0
        lmov    r4,4           # bytes of N to do
mod4_0:
        bperm   r3,r1,0x4443   # top byte of N, Z set if it is zero
        nz.lmov pc,mod4_s       # not zero: do the bit loop
        bperm   r1,r1,0x2104   # N := N << 8
        mov     r4,r4,-1       # one byte fewer (N != 0, so it stays > 0)
        lmov    pc,mod4_0
mod4_s:
        mov     r3,r0          # R := 0
        add     r0,r0          # C := 0, which the first rol of N takes in
mod4_1:
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        rol     r1,r1          # quotient bit in from C, next bit of N out to C
        divstep r3,r2
        mov     r4,r4,-1       # next byte (mov keeps C)
        nz.lmov pc,mod4_1
        rol     r1,r1          # the last quotient bit
        lmov    pc,mod4_e
mod4_z:
        mov     r3,r1          # remainder N, quotient 0
        mov     r1,r0
        lmov    pc,mod4_e
mod4_q:
        mov     r3,r0
mod4_e:
        mov     r1,r3
        mov     r13,r13
        mi.not  r1,r1,-1       # the remainder takes the sign of b
        POP     (r13)
        RTS     ()

__gbyt4:
        asr     r3,r1          # word offset
        asr     r3,r3
        add     r3,r2
        ld      r4,r3          # the word
        and     r1,r0,0x03     # byte number 0-3
        add     r1,r1          # x2: the table entries are 2 words
        add     r1,pc,gbyt4_tab - PC
        mov     pc,r1
gbyt4_tab:
        bperm   r1,r4,0x4440   # byte 0
        RTS     ()
        bperm   r1,r4,0x4441   # byte 1
        RTS     ()
        bperm   r1,r4,0x4442   # byte 2
        RTS     ()
        bperm   r1,r4,0x4443   # byte 3
        RTS     ()

__pbyt4:
        asr     r4,r1          # word offset
        asr     r4,r4
        add     r2,r4          # the word's address
        and     r1,r0,0x03     # byte number 0-3
        add     r1,r1
        add     r1,r1          # x4: the table entries are 4 words
        add     r1,pc,pbyt4_tab - PC
        ld      r4,r2          # the word
        mov     pc,r1
pbyt4_tab:
        bperm   r3,r3,0x4440   # byte 0
        bperm   r4,r4,0x3214
        or      r4,r3
        mov     pc,pc,pbyt4_fin - PC
        bperm   r3,r3,0x4404   # byte 1
        bperm   r4,r4,0x3240
        or      r4,r3
        mov     pc,pc,pbyt4_fin - PC
        bperm   r3,r3,0x4044   # byte 2
        bperm   r4,r4,0x3410
        or      r4,r3
        mov     pc,pc,pbyt4_fin - PC
        bperm   r3,r3,0x0444   # byte 3
        bperm   r4,r4,0x4210
        or      r4,r3
pbyt4_fin:
        sto     r4,r2
        RTS     ()

        # -----------------------------------------------------------------
        # __lsh_bytes, __rsh_bytes
        #
        # Called by the code sial2opc.py generates for lsh and rsh (added
        # 25/10/2026) when the shift distance is 8 or more, unsigned: shift by
        # whole bytes with bperm, leaving the last 0-7 places to the caller.
        # As natively, a distance of 32 or more gives 0, and a negative
        # distance shifts the other way, done here completely (minint gives 0,
        # where natively the value is unchanged).
        #
        # Entry
        # - R1 holds the value to shift (logical shift for rsh)
        # - R4 holds the distance, 8 or more unsigned
        # - R13 holds return address
        #
        # Exit
        # - R1 shifted
        # - R4 holds the places still to shift, 0-7
        # - all other registers preserved
        # -----------------------------------------------------------------
__lsh_bytes:
        cmp     r4,r0
        mi.lmov pc,__lsh_neg   # negative distance: shift right instead
        cmp     r4,r0,32
        c.mov   r1,r0          # 32 or more places gives 0
        c.mov   r4,r0
        c.mov   pc,r13
__lsh_b1:
        bperm   r1,r1,0x2104   # R1 := R1 << 8
        sub     r4,r0,8
        cmp     r4,r0,8
        c.lmov  pc,__lsh_b1
        RTS     ()

__rsh_bytes:
        cmp     r4,r0
        mi.lmov pc,__rsh_neg   # negative distance: shift left instead
        cmp     r4,r0,32
        c.mov   r1,r0          # 32 or more places gives 0
        c.mov   r4,r0
        c.mov   pc,r13
__rsh_b1:
        bperm   r1,r1,0x4321   # R1 := R1 >> 8 (logical)
        sub     r4,r0,8
        cmp     r4,r0,8
        c.lmov  pc,__rsh_b1
        RTS     ()

__lsh_neg:                     # R1 << R4 for R4 < 0 is R1 >> -R4
        not     r4,r4,-1       # R4 := -R4
        cmp     r4,r0,32
        c.mov   r1,r0          # 32 or more places (or minint) gives 0
        c.mov   r4,r0
        c.mov   pc,r13
__lsh_n1:
        LSR     (r1,r1)
        sub     r4,r0,1
        nz.lmov pc,__lsh_n1    # R4 ends at 0: no places left for the caller
        RTS     ()

__rsh_neg:                     # R1 >> R4 for R4 < 0 is R1 << -R4
        not     r4,r4,-1       # R4 := -R4
        cmp     r4,r0,32
        c.mov   r1,r0          # 32 or more places (or minint) gives 0
        c.mov   r4,r0
        c.mov   pc,r13
__rsh_n1:
        ASL     (r1)
        sub     r4,r0,1
        nz.lmov pc,__rsh_n1    # R4 ends at 0: no places left for the caller
        RTS     ()

        # ------------------------------------------------------------
        # sys()
        #
        # Provide a sys() call at global_vector 3 for BCPL to handle
        # the following functions in EQU directives (numbering to match libhdr.h)
        #
        # Entry -
        #     Routine will be called with BCPL stack frame
        #     r3      = new stack pointer
        #     r11     = old stack pointer
        #     [r11+0] = reserved to store old stack pointer
        #     [r11+1] = reserved to store return address (also in r13)
        #     [r11+2] = reserved to store entry address (also in r4)
        #     [r11+3] = first argument (also in r1=A) - System call ID
        #     [r11+4] = second argument ...
        #     r10     = next free memory address
        #
        # Exit -
        #     r11 restored to original value
        #     Other registers dependent on system call
        # ------------------------------------------------------------
        EQU     K_Sys_EXT,       68
        EQU     K_Sys_delay,     57
        EQU     K_Sys_platform,  54
        EQU     K_Sys_getsysval, 48
        EQU     K_Sys_putsysval, 49
        EQU     K_Sys_cputime,   30
        EQU     K_Sys_muldiv,    26 
        EQU     K_Sys_getvec,    21
        EQU     K_Sys_freevec,   22
        EQU     K_Sys_sawrch,    11
        EQU     K_Sys_wrch,      11
        EQU     K_Sys_sardch,    10
        EQU     K_Sys_rdch,      10
        EQU     K_Sys_quit,       0
        EQU     K_Sys_setcount,  -1
        # sys() for code from bcplcgopc7.b. Its calls arrive with r11 already the new P (the
        # old P at P!0), arguments 1-3 in r1-r3 and 4 onwards in the frame, and expect r5-r8
        # (register variables) to be kept. wrch and rdch go straight to the ROM (as
        # __Sys_sawrch and __Sys_sardch do); the others go through __sys, with arguments 2
        # and 3 put in the frame, r11 back as __sys expects, and r5-r8 saved.
__sys_regargs:
        cmp     r1,r0,K_Sys_sawrch
        z.lmov  pc,__sysr_wrch
        cmp     r1,r0,K_Sys_sardch
        z.lmov  pc,__sysr_rdch
        cmp     r1,r0,K_Sys_muldiv      # muldiv straight to its own entry (02/12/2026)
        z.lmov  pc,__sysr_muldiv
        sto     r2,r11,4
        sto     r3,r11,5
        mov     r3,r11                  # __sys makes its frame from r3
        ld      r11,r11
        PUSH    (r13)
        PUSH    (r5)
        PUSH    (r6)
        PUSH    (r7)
        PUSH    (r8)
        ljsr    r13,__sys               # returns with r11 the old P
        POP     (r8)
        POP     (r7)
        POP     (r6)
        POP     (r5)
        POP     (r13)
        RTS     ()
__sysr_wrch:
        PUSH    (r13)
        mov     r1,r2
        JSR     (__plat_wrch)
        POP     (r13)
        ld      r11,r11
        RTS     ()
__sysr_rdch:
        PUSH    (r13)
        PUSH    (r12)                   # __plat_rdch may change r12
        JSR     (__plat_rdch)
        POP     (r12)
        POP     (r13)
        ld      r11,r11
        RTS     ()
__sys:
        cmp     r1,r0,K_Sys_sawrch      # wrch and rdch first, without making a frame
        z.lmov  pc,__sys_wrch           # (added 13/11/2026)
        cmp     r1,r0,K_Sys_sardch
        z.lmov  pc,__sys_rdch
                                        # BCPL routine entry boilerplate:
        sto     r11,r3                  # Save old stack pointer into new frame
        mov     r11,r3                  # Update  stack pointer
        sto     r13,r11,1               # Save return address
        sto     r4,r11,2                # Save entry address
        sto     r1,r11,3                # Save first parameter = system call
        ld      r4,r11,4                # Get second parameter in r4
        lmov    r13,__sys_return        # provide return address for all syscalls

        cmp     r1,r0,K_Sys_EXT         # look for Sys_EXT first - like time critical code
        z.lmov  pc,__Sys_EXT
        cmp     r1,r0,K_Sys_muldiv      # then muldiv, which fixed-point programs call most (01/12/2026)
        z.lmov  pc,__Sys_muldiv
        cmp     r1,r0,K_Sys_delay
        z.lmov  pc,__Sys_delay        
        cmp     r1,r0,K_Sys_getvec
        z.lmov  pc,__Sys_getvec
        cmp     r1,r0,K_Sys_freevec
        z.lmov  pc,__Sys_freevec
        cmp     r1,r0,K_Sys_sawrch
        z.lmov  pc,__Sys_sawrch
        cmp     r1,r0,K_Sys_sardch
        z.lmov  pc,__Sys_sardch
        cmp     r1,r0,K_Sys_cputime    
        z.lmov  pc,__Sys_cputime
        cmp     r1,r0,K_Sys_platform
        z.lmov  pc,__Sys_platform
        cmp     r1,r0,K_Sys_getsysval
        z.lmov  pc,__Sys_getsysval
        cmp     r1,r0,K_Sys_putsysval
        z.lmov  pc,__Sys_putsysval
        
                                        # Small subset of codes for unimplemented calls which use a dummy function
                                        # rather than causing a system quite
        cmp     r1,r0,K_Sys_setcount    
        z.lmov  pc,__Sys_dummy
        ## Any other undecoded calls result in system exit
        lmov    pc,__Sys_quit
__sys_return:
                                         # BCPL routine exit boilerplate:
        ld r4,r11,1                      # move return address to r4
        ld r11,r11                       # restore old stack pointer
        mov pc,r4                        # return to calling routine

        # ------------------------------------------------------------
        # __sys_wrch, __sys_rdch
        #
        # sys(Sys_sawrch, ch) and sys(Sys_sardch) straight from __sys, with
        # no frame and no search for the call: as __Sys_sawrch and
        # __Sys_sardch, with the character in the new frame (r3) at P!4
        # (added 13/11/2026)
        # ------------------------------------------------------------
__sys_wrch:
        PUSH    (r13)
        PUSH    (r2)
        ld      r4,r3,4                 # the character
        mov     r1,r4
        JSR     (__plat_wrch)
        mov     r1,r4
        POP     (r2)
        POP     (r13)
        RTS     ()

__sys_rdch:
        PUSH    (r13)
        PUSH    (r12)   # __plat_rdch may change r12
        PUSH    (r2)
        JSR     (__plat_rdch)
        POP     (r2)
        POP     (r12)
        POP     (r13)
        RTS     ()

        # ------------------------------------------------------------
        # Sys_dummy()
        #
        # Provide a dummy call and return for some as-yet-unimplemented
        # functions to use.
        #
        # Entry:
        # Exit:
        #       r1  - holds data returned from function
        # ------------------------------------------------------------

__Sys_dummy:      
        RTS     ()                # return via sys function

        # ------------------------------------------------------------
        # Sys_getsysval
        #
        # Return a word from an absolute system memory address
        #
        # sys( Sys_getsysval, <addr> )
        #
        # Entry:
        #       r4  - holds address 
        #       r13 - hold return address (to clean up stack in main sys fn)
        #
        # Exit:
        #       r1  - return value
        #       all other registers preserved
        # ------------------------------------------------------------
__Sys_getsysval:
        ld      r1, r4            # Read address directly
        RTS     ()                # return via sys function
        # ------------------------------------------------------------
        # Sys_putsysval
        #
        # write a data word to an absolute system memory address
        #
        # sys( Sys_putsysval, <addr>, <data> )
        #
        # Entry:
        #       r4  - holds address 
        #       r13 - hold return address (to clean up stack in main sys fn)
        #       Mem[r11+5] points to data parameter
        # Exit:
        #       r1  - return value
        #       all other registers preserved
        # ------------------------------------------------------------
__Sys_putsysval:
        ld      r1,r11,5          # Get data parameter
        sto     r1, r4            # Write to address directly
        RTS     ()                # return via sys function
        # ------------------------------------------------------------
        # Sys_platform()
        #
        # Return the platform's number (__plat_id)
        #
        # sys( Sys_platform )
        #
        # Entry:
        #       r13 - hold return address (to clean up stack in main sys fn)
        #
        # Exit:
        #       r1  - platformid
        #       all other registers preserved
        # ------------------------------------------------------------
__Sys_platform:
        PUSH    (r13)
        PUSH    (r12)
        PUSH    (r3)
        PUSH    (r2)
        JSR     (__plat_id)
        POP     (r2)              # restore original r2 = Accumulator B
        POP     (r3)              # restore original r3 = Accumulator C
        POP     (r12)             # restore r12
        POP     (r13)             # restore return address
        RTS     ()                # return via sys function
        # ------------------------------------------------------------
        # Sys_cputime()
        #
        # Return number of ms since system ON time
        #
        # sys( Sys_cputime )
        #
        # Entry:
        #       r13 - hold return address (to clean up stack in main sys fn)
        #
        # Exit:
        #       r1  - cpu time in ms
        #       all other registers preserved
        # ------------------------------------------------------------
__Sys_cputime:
        PUSH    (r13)
        PUSH    (r12)
        PUSH    (r3)
        PUSH    (r2)
        JSR     (__plat_cputime)
        POP     (r2)              # restore original r2 = Accumulator B
        POP     (r3)              # restore original r3 = Accumulator C
        POP     (r12)             # restore r12
        POP     (r13)             # restore return address
        RTS     ()                # return via sys function
        # ------------------------------------------------------------
        # Sys_delay()
        #
        # Wait given number of ms
        #
        # sys( Sys_delay, delay_ms )
        #
        # Entry:
        #       r4  - holds delay in ms
        #       r13 - hold return address (to clean up stack in main sys fn)
        #
        # Exit:
        #       r6 used as workspace and trashed, all registers preserved
        # ------------------------------------------------------------
__Sys_delay:
        PUSH    (r13)
        PUSH    (r1)
        JSR     (__Sys_cputime)   # get time now
        mov     r6,r1             # move time into r6
__Sys_delay_l0: 
        JSR     (__Sys_cputime)   # get time now
        sub     r1,r6             # get difference from first call
        cmp     r1,r4             # > required time?
        mi.lmov pc, __Sys_delay_l0 # no, try again
        POP     (r1)
        POP     (r13)             # restore return address        
        RTS     ()                # return via sys function
        # ------------------------------------------------------------
        # Sys_EXT()
        #
        # Call a user function written in assembler
        #
        # sys( Sys_ext, <addr>, <parameter1>, <parameter2> ... )
        #
        # Entry:
        #       r4 - holds address of subroutine to call
        #       r13- hold return address (to clean up stack in main sys fn)
        #       Mem[r11+5] points to parameter2 ...
        #
        # Exit:
        #       r1  - holds data returned from function
        # ------------------------------------------------------------
__Sys_EXT:
        PUSH    (r13)
        PUSH    (r2)
        ld      r1, r11,5         # get parameter1 in r1
        mov     r2, r11,6         # use r2 to point to vector of other parameters
        jsr     r13, r4            # call user routine
        POP     (r2)
        POP     (r13)
        RTS     ()                # return via sys function
        # ------------------------------------------------------------
        # Sys_getvec()
        #
        # Allocate a block of memory on request.
        #
        # Entry:
        #       r4 - holds number of words requested
        # Exit:
        #       r1  - holds pointer to memory area
        #       r10 - memory pointer decremented by size of vector requested
        # ------------------------------------------------------------
__Sys_getvec:
        PUSH    (r13)
        sub     r10,r4,1          # update free pointer
        mov     r1,r10            # return free pointer in r1
        POP     (r13)
        RTS()
        # ------------------------------------------------------------
        # Sys_freevec()
        #
        # Free a block of memory on request.
        #
        # ** Just returns with no change - memory management not implemented **
        #
        # Entry:
        #       r1 - holds number of words requested
        # Exit:
        #       no change
        # ------------------------------------------------------------
__Sys_freevec:
        RTS()
        # ------------------------------------------------------------
        # Sys_quit()
        #
        # immediate return to system
        # ------------------------------------------------------------
__Sys_quit:
        mov     r14,r9                  # restore stack ready to exit
        lmov    pc,__sys_exit        # jump to exit of start proc


        # ------------------------------------------------------------
        # Sys_sawrch()
        #
        # Print character in A
        #
        # Entry:
        #       r4 char to be printed
        # Exit:
        #       all registers preserved
        # ------------------------------------------------------------
__Sys_wrch:
__Sys_sawrch:
        PUSH    (r13)
        PUSH    (r2)
        mov     r1,r4
        JSR     (__plat_wrch)
        mov     r1,r4
        POP     (r2)
        POP     (r13)
        RTS     ()

        # ------------------------------------------------------------
        # Sys_sardch()
        #
        # Read character in A
        #
        # Entry:
        #
        # Exit:
        #       r1 = fetched character
        #       all registers preserved
        # ------------------------------------------------------------
__Sys_rdch:
__Sys_sardch:
        PUSH    (r13)
        PUSH    (r12)   # __plat_rdch may change r12
        PUSH    (r2)
        JSR     (__plat_rdch)
        POP     (r2)
        POP     (r12)
        POP     (r13)
        RTS     ()


