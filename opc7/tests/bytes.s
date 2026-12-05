        # bytes.s - test of bext and bdep (added 05/12/2026), byte extract and deposit with the
        # byte number in a register (bits 7:0 are byte 0):
        #   bext rd, rs, imm   rd := byte (rd & 3) of rs+imm, the other bits 0
        #   bdep rd, rs, imm   rd := bits 7:0 of rs+imm put in byte (rd & 3), the other bits 0
        # Both set Z and S from rd; C and V are kept.
        #
        # For every value w in the table and byte number k = 0..3 it checks bext against
        # (w >> 8k) & 255 and bdep against (w & 255) << 8k, made by shifts (no byte instructions),
        # bdep with the byte number's higher bits set (k + 8): one character per value, '.' if
        # all are right, 'X' if a bext is wrong, 'D' if a bdep is (D wins). Last it checks an
        # immediate, rd = rs, the flags and a failed predicate, and prints 'K' ('F' if not).
        # Expected output:
        #
        #   ........
        #   K

        EQU     NVALS, 8

        mov     r10, r0, 0              # i: index of w
rowloop:
        ld      r7, r10, values         # w
        mov     r12, r0, 46             # '.'
        mov     r9, r0, 0               # k
laneloop:
        mov     r1, r9
        bext    r1, r7                  # byte k of w
        mov     r5, r7                  # reference: w >> 8k
        mov     r4, r9
rshift: cmp     r4, r0
        z.mov   pc, r0, rdone
        mov     r6, r0, 8
rbit:   lsr     r5, r5
        sub     r6, r0, 1
        nz.mov  pc, r0, rbit
        sub     r4, r0, 1
        mov     pc, r0, rshift
rdone:  and     r5, r0, 0xFF
        cmp     r1, r5
        nz.mov  r12, r0, 88             # 'X'

        mov     r2, r9, 8               # k + 8: only bits 1:0 count
        bdep    r2, r7                  # w's byte 0 in byte k
        mov     r5, r7                  # reference: (w & 255) << 8k
        and     r5, r0, 0xFF
        mov     r4, r9
lshift: cmp     r4, r0
        z.mov   pc, r0, ldone
        mov     r6, r0, 8
lbit:   add     r5, r5
        sub     r6, r0, 1
        nz.mov  pc, r0, lbit
        sub     r4, r0, 1
        mov     pc, r0, lshift
ldone:  cmp     r2, r5
        nz.mov  r12, r0, 68             # 'D'

        add     r9, r0, 1
        cmp     r9, r0, 4
        nz.mov  pc, r0, laneloop
        mov     r1, r12
        ljsr    r13, oswrch
        add     r10, r0, 1
        cmp     r10, r0, NVALS
        nz.mov  pc, r0, rowloop
        mov     r1, r0, 10
        ljsr    r13, oswrch

        # the other cases
        mov     r12, r0, 75             # 'K'
        mov     r1, r0, 1               # an immediate: byte 1 of 0 + 0x2300 is 0x23
        bext    r1, r0, 0x2300
        cmp     r1, r0, 0x23
        nz.mov  r12, r0, 70             # 'F'
        mov     r1, r0, 0x0102          # rd = rs: byte 2 of 0x0102 is 0
        bext    r1, r1
        nz.mov  r12, r0, 70             # (Z set by bext)
        cmp     r1, r0
        nz.mov  r12, r0, 70
        mov     r1, r0, 0x83            # rd = rs: 0x83 in byte 3 (0x83 & 3)
        bdep    r1, r1
        pl.mov  r12, r0, 70             # (S set by bdep)
        mov     r2, r0
        movt    r2, r0, 0x8300          # 0x83000000
        cmp     r1, r2
        nz.mov  r12, r0, 70
        mov     r3, r0, -1              # C := 1
        add     r3, r3
        mov     r1, r0, 1
        mov     r2, r0, 0x7F00
        bext    r1, r2                  # 0x7F: C kept, Z and S clear
        nc.mov  r12, r0, 70
        z.mov   r12, r0, 70
        mi.mov  r12, r0, 70
        cmp     r1, r0, 0x7F
        nz.mov  r12, r0, 70
        mov     r1, r0, 2               # a failed predicate leaves rd
        cmp     r0, r0                  # Z set
        nz.bext r1, r7
        nz.bdep r1, r7
        cmp     r1, r0, 2
        nz.mov  r12, r0, 70
        mov     r1, r12
        ljsr    r13, oswrch
        mov     r1, r0, 10
        ljsr    r13, oswrch
        halt    r0, r0, 0x999

values: WORD    0
        WORD    0xFFFFFFFF
        WORD    0x12345678
        WORD    0x80FF7F01
        WORD    0xDEADBEEF
        WORD    0x00000080
        WORD    0x7F000000
        WORD    0x0000FF00

        # --------------------------------------------------------------
        #
        # oswrch
        #
        # Output a single ascii character to the uart
        #
        # Entry:
        #       r1 is the character to output
        # Exit:
        #       r2 used as temporary
        # ---------------------------------------------------------------
oswrch:
oswrch_loop:
        in      r2, r0, 0xfe08
        asr     r2, r2
        and     r2, r0, 0x4000
        nz.sub  pc,r0, PC-oswrch_loop
        and     r1,r0,0x00FF
        out     r1, r0, 0xfe09
        mov     pc,r13
