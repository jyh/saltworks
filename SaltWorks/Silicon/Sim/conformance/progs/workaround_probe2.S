// workaround_probe2.S — two things the erratum says of the doubled LW since 2026-12-22, measured at the
// PINS on the fabricated design: a STORE between the two (to another address, and to the loaded one),
// and a load whose destination is its own base register (rd == rs1), with x0 as the first destination.
// The image fits in 256 B, so the host takes the address from the pins too (no +addrnet).
#include "riscv_test.h"
RVTEST_CODE_BEGIN
  la   x20, out
  la   x21, dat
  li   x9, 0xaaaa5555
  // ---- a store between the two LWs ---------------------------------------------------------
  lw x5, 0(x21) ; sw x9, 64(x20) ; lw x5, 0(x21) ; sw x5, 0(x20)    // r0  another address: dat[0]
  lw x6, 4(x21) ; sw x9, 4(x21)  ; lw x6, 4(x21) ; sw x6, 4(x20)    // r1  the LOADED address
  lw x6, 4(x21) ; lw x6, 4(x21)  ; sw x6, 8(x20)                    // r2  the pair again, after the store
  // ---- rd == rs1 ---------------------------------------------------------------------------
  mv x7, x21 ; lw x0, 8(x7) ; lw x7, 8(x7) ; sw x7, 12(x20)         // r3  x0 first, then rd = rs1
  lw x0, 0(x21) ; lw x8, 0(x21) ; sw x8, 16(x20)                    // r4  x0 first, rd != rs1
  mv x7, x21 ; lw x7, 8(x7) ; sw x7, 20(x20)                        // r5  a single LW, rd = rs1
  li a0, 1; la a1, tohost; sw a0, 0(a1)
1: j 1b
RVTEST_CODE_END
RVTEST_DATA_BEGIN
dat: .word 0x11111111, 0x22222222, 0x33333333
out: .fill 17, 4, 0
RVTEST_DATA_END
