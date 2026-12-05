OPC7 Definition
-----------------

OPC-7 is a pure 32 bit [One Page Computer](.) with a 16 entry register file based very largely on the earlier
OPC-5LS machine.

All memory accesses are 32 bits wide and instructions are encoded in a single word in one of two formats ::

Standard instructions

    ppp ooooo dddd ssss  nnnnnnnnnnnnnnnn
      \    \   \     \           \_______  16b operand field
       \    \   \_____\___________________  4b source and destination registers
        \    \____________________________  5b instruction opcode
         \________________________________  3b predicate bits                         

Long instructions

    ppp ooooo dddd nnnn  nnnnnnnnnnnnnnnn
      \    \   \     \___________\________ 20b operand field
       \    \   \_________________________  4b destination registers
        \    \____________________________  5b instruction opcode
         \________________________________  3b predicate bits                         

On reset the processor will start executing instructions from location 0.

OPC-7 has a 16 entry register file. Most instructions specify one register as a source and another as both source
and destination, using the two 4 bit fields in the encoding. Two of the registers have special purposes:

  * R0 holds 'all-zeros'. It is legal to write to R0 but this has no effect on the register contents.
  * R15 is the program counter. This can be written or read like any other register. Reading it gives the
    address of the next instruction, and writing it is a jump, which leaves the flags unchanged.

The address bus and program counter are 20b wide rather than a full 32 bits. Whenever the program counter is
loaded into another register the top 12 bits will be zeroed.

Sign Extension

All 20b and 16b operands are sign-extended to a full 32b word length.

The valid range of a 16b immediate is 0x0000->0x7FFF and 0xFFFF8000->0xFFFFFFFF, with the exception of operands for the IN and OUT
instructions. The IO address range is limited to 16 address bits anyway so any 16b constant is valid for those two instructions.

Addressing Modes and Effective Address/Data Computation
-------------------------------------------------------

The 20b effective address or data (ED or EA) for all instructions is created by adding the 16b operand to the source register for standard
format instructions or is taken directly from the 20b operand word for long instructions. By using combinations of the zero register and zero
operands with the LD and STO instructions the following addressing modes are supported:

  |  Mode          | Source Reg | Operand   |  Effective address/Data  | Comment                 |
  |--------------- |------------|-----------|--------------------------|-------------------------|
  | Direct         | R0         | \<addr\>  | mem[\<addr\>]            | 16b operand             |
  | Indirect       | \<reg\>    | 0         | mem[\<reg\>]             | 16b operand             |
  | Indexed        | \<reg\>    | \<index\> | mem[\<reg\> + \<index\>] | 16b operand             |
  | Immediate      | R0         | \<immed\> | \<immed\>                | 16b operand             |
  | Long Immediate | -          | \<immed\> | \<immed\>                | 20b operand             |

Processor Status Register
-------------------------

The processor has a 32 bit processor status register, although only 9 bits are used: overflow in bit 31, the SWI
bits in bits 7-4, then EI, sign, carry and zero in bits 3-0. Included in these are four processor status flags
which are set by the instructions themselves - calculation of the EA/ED values has no effect on them - and 5 bits
related to interrupt handling. A flag that an instruction does not set keeps its value. 

  * SWI      - 4 bits used to identify a software interrupt. Writing a non-zero value here triggers a SWI.
  * EI       - used to enable or disable hardware interrupts
  * Carry    - set or cleared only by arithmetic operations (the carry out of add, sub, cmp and scmp), by the
               shifts and rotates (the bit shifted out) and by DIVSTEP (whether it subtracted); MULSTEP reads it
               and leaves it alone
  * Zero     - set on every instruction that writes a result to a register, according to that result (writing R0
               sets it from the result too). Stores, OUT, writes to R15 and RTI leave it alone, and PUTPSR sets it directly
  * Sign     - set when the MSB of the result is a '1'; for SCMP, set when the first operand is less than the
               second as signed numbers (the result's MSB exclusive-or overflow)
  * Overflow - set when an addition, subtraction or compare of two like signed operands results in a change of
               sign in the result; other instructions leave it alone

An instruction whose predicate fails changes no flags.

Instruction Set
---------------

![OPC7 Instruction Set](./opc7_instruction_set.png)

Notes:

  * Where a [p.] is shown in the table, the instruction can be prefixed with a predicate (see table below) for conditional execution dependent on the state of the chosen flags
  * All effective data/address calculations are truncated to 32 bits and do not affect any of the processor flags
  * GETPSR ignores its immediate field: it reads the PSR as it is
  * add rd,rd can be used to synthesize an arithmetic shift left (asl) instruction
  * MULSTEP and DIVSTEP do one bit each of a software multiply or divide: see Multiply and Divide Steps below
  * BEXT and BDEP extract and deposit a byte chosen by a register: see Byte Extract and Deposit below

Multiply and Divide Steps
-------------------------

OPC7 has no multiply or divide instruction. Instead, two one-cycle instructions each do one bit of a shift-and-add
multiply or a shift-and-subtract divide, the bit coming in through the carry flag, so that a multiply or divide is
two instructions a bit:

  | #  | Opcode | Mnemonic                | EA/ED Calc     | Function                                                         |
  |----|--------|-------------------------|----------------|------------------------------------------------------------------|
  | 15 | 01111  | [p.]mulstep rd,rs,imm   | EAD = rs + imm | rd <- {rd[30:0],0} + (C ? EAD : 0)                               |
  | 23 | 10111  | [p.]divstep rd,rs,imm   | EAD = rs + imm | t = {rd,C} (33 bits); if t >= EAD: {C,rd} <- {1, t - EAD} else {C,rd} <- {0, t[31:0]} |

Both set the zero and sign flags from the result. MULSTEP leaves carry and overflow alone; DIVSTEP sets carry to
whether it subtracted (the next quotient bit) and leaves overflow alone. The comparison in DIVSTEP is of 33 bits, so
that it also continues a division of a longer dividend.

A multiply, low 32 bits of the product (r1 := r3 * r2), takes the multiplier's bits into carry from the top:

        mov     r1, r0              # product := 0
    loop32:                         # 32 times (or fewer, after skipping the multiplier's leading zero bytes)
        add     r3, r3              # next multiplier bit to C
        mulstep r1, r2              # product := 2 * product + (C ? r2 : 0)

The low 32 bits of a product are the same for signed and unsigned operands. An unsigned divide (r1 := r1 / r2,
r3 := the remainder) shifts the dividend's bits out of r1 into carry and the quotient bits in:

        mov     r3, r0              # remainder := 0
        add     r0, r0              # C := 0
    loop32:                         # 32 times
        rol     r1, r1              # quotient bit in from C, next dividend bit out to C
        divstep r3, r2              # remainder := 2 * remainder + C, less r2 if that is >= r2; C := the quotient bit
        rol     r1, r1              # (after the loop) the last quotient bit

Predication
-----------

All instructions can have predicated execution and this is determined by the three instruction MSBs and indicated by
a prefix on the instruction mnemonic in the assembler.

  | P0 | P1 | P2 | Asm Prefix | Function                                           |
  |----|----|----|------------|----------------------------------------------------|
  |  0 |  0 |  0 | 1. or none | Always execute                                     |
  |  0 |  0 |  1 | 0.         | Never execute (nop)                                |
  |  0 |  1 |  0 | z.         | Execute if Zero flag is set                        |
  |  0 |  1 |  1 | nz.        | Execute if Zero flag is clear                      |
  |  1 |  0 |  0 | c.         | Execute if Carry flag is set                       |
  |  1 |  0 |  1 | nc.        | Execute if Carry flag is clear                     |
  |  1 |  1 |  0 | mi.        | Execute if Sign flag is set                        |
  |  1 |  1 |  1 | pl.        | Execute if Sign flag is clear                      |

The overflow flag is stored in the MSB of the PSR, but cannot be used in predication directly. For signed comparisons
use SCMP, which folds overflow into the sign flag, so that `mi.` and `pl.` after it test signed less-than and
greater-or-equal. To check for overflow itself, first read the PSR into R0 (or any other register) and then check the
sign flag, i.e.

       getpsr R0, PSR
    mi.mov    PC, R0, exit_on_overflow  

Byte Permute Function
---------------------
							
OPC7 has a powerful byte permute function which can perform various byte-wise shifts, rotations, swaps and replication.		
							
Bytes are picked from the source register (rs) and placed into the destination register (rd) according to the bit pattern
provided in the 16b immediate data. The lower 16 bits of this control word are split into 4 nybbles. The lower two bits
of each nybble determine which byte of the source will be placed in the corresponding byte position of the destination.
Bytes (and nybbles) are numbered from 3 down to 0 reading from left to right (MSB to LSB). This is best illustrated
with some simple examples:
							
    BPERM rd,rs,0x3210  Copies rs unchanged - all bytes are put back in their original positions
    BPERM rd,rs,0x0123  Reverses the order of the bytes					
    BPERM rd,rs,0x0321  Byte-wise rotate right					
    BPERM rd,rs,0x2103  Byte-wise rotate left					
    BPERM rd,rs,0x1032  Half-word swap/rotate					
    BPERM rd,rs,0x0000  Replicate byte 0 into all bytes					
    BPERM rd,rs,0x2301  Shuffle bytes (rotate within half-words)					
							
In addition to picking bytes from the source, it's possible also to specify that bytes should be zeroed by setting bit 2
of the appropriate control word nybble. Again, with some examples

    BPERM rd,rs,0x4444  Zeroes all bytes in the destination 
    BPERM rd,rs,0x4441  Zeroes the upper 3 bytes of the destination and 
                        moves byte 1 from the source reg into byte zero

Byte Extract and Deposit
------------------------

BPERM's control is in the instruction. For a byte whose number is only known at run time (a string's characters,
packed four to a word), two instructions take the byte number from the destination register instead, its bottom two
bits (bytes are numbered as for BPERM: byte 0 is bits 7-0):

  | #  | Opcode | Mnemonic                | EA/ED Calc     | Function                                                         |
  |----|--------|-------------------------|----------------|------------------------------------------------------------------|
  | 20 | 10100  | [p.]bext rd,rs,imm      | EAD = rs + imm | rd <- byte rd[1:0] of EAD, in bits 7-0; the other bits 0          |
  | 21 | 10101  | [p.]bdep rd,rs,imm      | EAD = rs + imm | rd <- EAD[7:0] in byte rd[1:0]; the other bits 0                  |

Both set the zero and sign flags from the result and leave carry and overflow alone. With a byte address b (a word
address times 4 plus the byte number), reading the byte (r1 := byte b of memory, b in r1):

        asr     r3, r1              # the word address: b / 4
        asr     r3, r3
        ld      r3, r3              # the word
        bext    r1, r3              # byte b & 3 of it

and writing the byte in r3 (r1 = b again):

        asr     r4, r1
        asr     r4, r4              # the word address
        mov     r2, r1
        bdep    r2, r0, 255         # a mask of the byte's place
        bdep    r1, r3              # the new byte in its place
        not     r2, r2
        ld      r3, r4
        and     r3, r2              # the word without the old byte
        or      r3, r1              # and with the new
        sto     r3, r4

(Added 05/12/2026, in opcodes 0x14 and 0x15, which were unused.)
							  
Interrupts
----------
  
OPC7 has two interrupt inputs for hardware interrupts: int\_b[1:0].
  
If either of these inputs is taken low while the EI bit is set, then the processor will finish executing the current instruction and jump to a restart vector at either 0x0002 (for int\_b[0]) or 0x0004 (for int\_b[1]). If both interrupt pins are low at the same time then the processor will jump to 0x0004 to service int\_b[1] first.

Taking an interrupt saves the return address and the flags (V, EI, S, C and Z), and clears EI so that the handler is not
itself interrupted. RTI PC,PC returns to the saved address and restores the saved flags, with the SWI bits cleared, so the
interrupted code sees its flags unchanged. On reset the processor starts at location 0 with interrupts disabled.
  
Additionally there is an ability to cause software interrupts by writing a non-zero value to the SWI bits (see above) using the PUTPSR instruction. Software interrupts are also vectored to address 0x0002 in common with the hardware interrupt for int\_b[0]. The interrupt service routine is responsible for reading the processor status register to determine the interrupt source.
