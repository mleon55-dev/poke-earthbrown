@ Test-only VBlank stall, for a disposable copy of the ROM. run.py writes it
@ over an unused function and redirects Compose's CpuFastSet calls to it.
@ When armed, the chosen copy first waits for a whole VBlank interrupt, with
@ interrupts left as the game had them, so VBlank runs partway through a
@ composition. r0-r2 pass through to CpuFastSet.
@ Control: +0 copies left before the stall (0 = off), +4 1 while waiting,
@          2 once VBlank has run.
        .syntax unified
        .thumb
        .equ CONTROL, 0x0203FE00            @ unused top of EWRAM
        .equ VBLANK_COUNTER, 0x030030F0 + 0x24 @ gMain.vblankCounter2

        push {r4, r5}
        ldr r4, =CONTROL
        ldr r3, [r4]
        cmp r3, #0
        beq copy
        subs r3, #1
        str r3, [r4]
        bne copy
        movs r3, #1
        str r3, [r4, #4]
        ldr r5, =VBLANK_COUNTER
        ldr r3, [r5]
wait:   ldr r4, [r5]
        cmp r3, r4
        beq wait
        ldr r4, =CONTROL
        movs r3, #2
        str r3, [r4, #4]
copy:   swi 0x0C                            @ CpuFastSet
        pop {r4, r5}
        bx lr
        .align 2
        .pool
