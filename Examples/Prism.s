.text
.globl _main
_main:
  mov w2, #16384
  mov w3, #0
loop:
  eor w4, w3, w1
  lsl w5, w4, #7
  orr w4, w4, w5
  movk w4, #0xff68, lsl #16
  str w4, [x0], #4
  add w3, w3, #1
  subs w2, w2, #1
  b.ne loop
  mov w0, #42
  ret
