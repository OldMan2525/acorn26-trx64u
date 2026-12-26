@ sim/full: the drives as RISC OS reaches them, by the real a23, MEMC, IOC and FIQ. Results at physical 0x6000 (words), 0x6FF0 = progress, sectors at 0x10000 / 0x20000.
        .arch armv2a
        .text
        ldr     pc, =start
        .ltorg
start:  ldr     r0, =0x360000C          @ MEMC control: 32 KB pages
        str     r0, [r0]
        mov     r0, #0x3800000          @ physical page 0 = logical page 0
        str     r0, [r0]
        ldr     r0, =0xFC007FFF         @ the cache as RISC OS 3 sets it on an ARM3: logical RAM and ROM cacheable
        mcr     p15, 0, r0, c3, c0
        ldr     r0, =0x00007FFF
        mcr     p15, 0, r0, c4, c0
        mov     r0, #0
        mcr     p15, 0, r0, c5, c0
        mcr     p15, 0, r0, c1, c0
        mov     r0, #1
        mcr     p15, 0, r0, c2, c0
        ldr     r12, =0x2006000
        ldr     sp, =0x2008000
        mov     r0, #0
        str     r0, [r12, #0xFF0]
        @ the FIQ handler to 0x1C
        adr     r1, fiq
        mov     r2, #0x2000000
        add     r2, r2, #0x1C
        mov     r3, #20
1:      ldr     r0, [r1], #4
        str     r0, [r2], #4
        subs    r3, r3, #1
        bne     1b
        ldr     r4, =0x3200000          @ IOC
        ldr     r5, =0x3310000          @ FDC
        ldr     r6, =0x3350000          @ latches
        mov     r0, #0
        strb    r0, [r4, #0x18]         @ masks off
        strb    r0, [r4, #0x28]
        strb    r0, [r4, #0x38]
        teqp    pc, #0x0C000001         @ FIQ mode, both off
        mov     r0, r0
        ldr     r8, =0x3200000
        ldr     r9, =0x2010000
        ldr     r10, =0x3310000
        mov     r11, #0
        teqp    pc, #0x08000003         @ SVC, IRQ off, FIQ on
        mov     r0, r0
        mov     r0, #0x00
        strb    r0, [r6, #0x18]         @ controller reset
        mov     r0, #0x08
        strb    r0, [r6, #0x18]
        mov     r0, #0x9E               @ drive 0, side line high (side 0), motor on, in use
        strb    r0, [r6, #0x40]
        mov     r0, #3
        strb    r0, [r4, #0x38]         @ FIQ mask: DRQ, IRQ
        mov     r0, #1
        str     r0, [r12, #0xFF0]
        mov     r0, #0x08               @ restore
        bl      fdcmd
        str     r0, [r12, #0]
        mov     r0, #2
        str     r0, [r12, #0xFF0]
        mov     r0, #2                  @ sector 2
        strb    r0, [r5, #8]
        mov     r0, #0x88
        bl      fdcmd
        str     r0, [r12, #4]
        mov     r0, #3
        str     r0, [r12, #0xFF0]
        @ ---- the IDE drive: podule 0, registers at 0x2800; the accesses of IDEFS 1.24
        ldr     r7, =0x3242800
        mov     r0, #0xA0
        strb    r0, [r7, #0x18]
        ldrb    r1, [r7, #0x18]
        str     r1, [r12, #8]
        mov     r0, #2                  @ two sectors from sector 7 (LBA 6), four registers in a row
        mov     r1, #7
        mov     r2, #0
        strb    r0, [r7, #0x08]
        strb    r1, [r7, #0x0C]
        strb    r2, [r7, #0x10]
        strb    r2, [r7, #0x14]
        ldrb    r0, [r7, #0x08]
        ldrb    r1, [r7, #0x0C]
        orr     r0, r0, r1, lsl #8
        str     r0, [r12, #0x10]
        mov     r0, #0x20
        bl      idecmd
        ldr     r9, =0x2020000
        ldr     r6, =0xFFFF
        mov     r3, #2
2:      ldrb    r0, [r7, #0x1C]
        tst     r0, #1
        bne     9f
        tst     r0, #0x08
        beq     2b
        mov     r2, #128
3:      ldr     r5, [r7]                @ two halves, one after the other
        ldr     r0, [r7]
        and     r5, r5, r6
        orr     r5, r5, r0, lsl #16
        str     r5, [r9], #4
        subs    r2, r2, #1
        bne     3b
        subs    r3, r3, #1
        bne     2b
        ldrb    r0, [r7, #0x1C]
        str     r0, [r12, #12]
        mov     r0, #4
        str     r0, [r12, #0xFF0]
        @ write them back to LBA 20, as the driver does: a word as two stores in a row
        mov     r0, #2
        mov     r1, #21
        strb    r0, [r7, #0x08]
        strb    r1, [r7, #0x0C]
        mov     r0, #0x30
        bl      idecmd
        ldr     r9, =0x2020000
        mov     r3, #2
2:      ldrb    r0, [r7, #0x1C]
        tst     r0, #1
        bne     9f
        tst     r0, #0x08
        beq     2b
        mov     r2, #128
3:      ldr     r5, [r9], #4
        mov     r0, r5, lsl #16
        str     r0, [r7]
        str     r5, [r7]
        subs    r2, r2, #1
        bne     3b
4:      ldrb    r0, [r7, #0x1C]
        tst     r0, #0x80
        bne     4b
        subs    r3, r3, #1
        bne     2b
        str     r0, [r12, #0x14]
        mov     r0, #5
        str     r0, [r12, #0xFF0]
9:      b       9b
idecmd: strb    r0, [r7, #0x1C]
        mov     r0, #0x14
1:      subs    r0, r0, #1
        bne     1b
1:      ldrb    r0, [r7, #0x1C]
        tst     r0, #0x80
        bne     1b
        mov     pc, lr
        @ command r0; back when the FIQ handler saw the controller's IRQ; r0 = its status
fdcmd:  mov     r1, #0
        str     r1, [r12, #0x20]
        strb    r0, [r5]
1:      ldr     r0, [r12, #0x20]
        tst     r0, #0x100
        beq     1b
        and     r0, r0, #0xFF
        mov     pc, lr
        .ltorg
fiq:    ldrb    r11, [r8, #0x30]
        tst     r11, #1
        ldrneb  r12, [r10, #0x0C]
        strneb  r12, [r9], #1
        tst     r11, #2
        ldrneb  r12, [r10]
        orrne   r12, r12, #0x100
        movne   r13, #0x2000000
        addne   r13, r13, #0x6000
        strne   r12, [r13, #0x20]
        subs    pc, lr, #4
