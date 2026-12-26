"""MicroPython's `rp2`: the board's library asks for it when it is imported, and uses it for clocks below 3 Hz only"""


class PIO:
    OUT_HIGH = 3


def asm_pio(**options):
    return lambda program: program
