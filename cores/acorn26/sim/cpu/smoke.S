@ a23 smoke program. Results stored sequentially at 0x6000 (index in comments), signature at 0x7000.
        .arch armv2a
        .text
        .org 0
        b       start
        b       .               @ undef
        b       .               @ swi
        b       .               @ prefetch abort
        b       .               @ data abort
        b       .               @ addr exc
        b       .               @ irq
        b       .               @ firq
start:
        mov     sp, #0x8000
        mov     r12, #0x6000
        @ ALU
        mov     r0, #5
        add     r1, r0, #7              @ 0  12
        str     r1, [r12], #4
        sub     r2, r1, #2              @ 1  10
        str     r2, [r12], #4
        and     r3, r1, #0xA            @ 2  8
        str     r3, [r12], #4
        orr     r4, r1, #0x30           @ 3  0x3c
        str     r4, [r12], #4
        movs    r5, #0
        moveq   r6, #1                  @ 4  1
        movne   r6, #2
        str     r6, [r12], #4
        subs    r7, r0, #6              @ 5-6 = -1: N
        movmi   r8, #0x11
        movpl   r8, #0x22
        str     r8, [r12], #4           @ 5  0x11
        mvn     r9, #0
        adds    r9, r9, #1              @ 0, C=1, Z=1
        movcs   r10, #3
        movcc   r10, #7
        str     r10, [r12], #4          @ 6  3
        movne   r11, #9
        moveq   r11, #4
        str     r11, [r12], #4          @ 7  4
        @ barrel shift by register
        mov     r0, #3
        mov     r1, #0x10
        mov     r2, r1, lsl r0
        str     r2, [r12], #4           @ 8  0x80
        mov     r3, r1, lsr r0
        str     r3, [r12], #4           @ 9  2
        mvn     r4, #0
        mov     r5, r4, asr r0
        str     r5, [r12], #4           @ 10 0xFFFFFFFF
        mov     r6, #0x81
        mov     r6, r6, ror r0
        str     r6, [r12], #4           @ 11 0x30000010
        @ MUL / MLA
        mov     r0, #7
        mov     r1, #6
        mul     r2, r0, r1
        str     r2, [r12], #4           @ 12 42
        mov     r3, #100
        mla     r4, r0, r1, r3
        str     r4, [r12], #4           @ 13 142
        @ LDR/STR byte + word
        ldr     r0, =0x11223344
        mov     r5, #0x6100
        str     r0, [r5]
        ldrb    r1, [r5, #1]
        str     r1, [r12], #4           @ 14 0x33
        mov     r2, #0
        str     r2, [r5, #4]
        mov     r3, #0xAB
        strb    r3, [r5, #6]
        ldr     r4, [r5, #4]
        str     r4, [r12], #4           @ 15 0x00AB0000
        @ LDM/STM with writeback
        mov     r0, #1
        mov     r1, #2
        mov     r2, #3
        mov     r3, #4
        stmdb   sp!, {r0-r3}
        mov     r0, #0
        mov     r3, #0
        ldmia   sp!, {r0-r3}
        str     sp, [r12], #4           @ 16 0x8000
        str     r0, [r12], #4           @ 17 1
        str     r3, [r12], #4           @ 18 4
        mov     r4, #0x6200
        mov     r5, #0x55
        mov     r6, #0x66
        mov     r7, #0x77
        stmia   r4!, {r5-r7}
        str     r4, [r12], #4           @ 19 0x620c
        ldr     r8, [r4, #-4]
        str     r8, [r12], #4           @ 20 0x77
        @ SWP
        mov     r3, #0x6300
        ldr     r0, =0xAAAA
        str     r0, [r3]
        ldr     r1, =0x5555
        swp     r2, r1, [r3]
        str     r2, [r12], #4           @ 21 0xAAAA
        ldr     r0, [r3]
        str     r0, [r12], #4           @ 22 0x5555
        @ BL / return
        bl      func
        str     r0, [r12], #4           @ 23 0x77
        @ cp15
        mrc     p15, 0, r0, c0, c0, 0
        str     r0, [r12], #4           @ 24 0x41560300
        mcr     p15, 0, r0, c1, c0, 0   @ flush
        mvn     r0, #0
        mcr     p15, 0, r0, c3, c0, 0   @ cacheable = all
        mov     r0, #1
        mcr     p15, 0, r0, c2, c0, 0   @ cache on
        mrc     p15, 0, r1, c3, c0, 0
        str     r1, [r12], #4           @ 25 0xFFFFFFFF
        mrc     p15, 0, r1, c2, c0, 0
        str     r1, [r12], #4           @ 26 1
        @ array loop, 4 passes x 8 words, cache on
        mov     r2, #0
        mov     r3, #4
outer:  adr     r0, array
        mov     r1, #8
inner:  ldr     r4, [r0], #4
        add     r2, r2, r4
        subs    r1, r1, #1
        bne     inner
        subs    r3, r3, #1
        bne     outer
        str     r2, [r12], #4           @ 27 144
        ldr     r1, =0xC0FFEE00
        orr     r0, r1, r2
        ldr     r2, =0x7000
        str     r0, [r2]
spin:   b       spin
func:   mov     r0, #0x77
        mov     pc, lr
        .ltorg
        .org 0x400
array:  .word 1,2,3,4,5,6,7,8
