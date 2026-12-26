"""The demo board as nets: what the RP2350 drives, what the chip drives, what pulls. It runs under MicroPython.

The chip is the shuttle's multiplexer (github.com/TinyTapeout/tt-multiplexer, docs/INFO.md) with three designs
behind it: a ROM at 0, the factory test at 1, and at 46 our tile, the submitted Verilog in vvp behind two FIFOs.
The GPIO numbers are those of the demo board DBv3. A value that the simulator does not know (x) becomes a 0 or a 1,
as on a real pin, and is counted.
"""

import binascii

ENA, SEL_RST, SEL_INC, FPGA, RST, BUTTON, CLK, UI, UIO, UO = 0, 1, 2, 10, 14, 15, 16, 17, 25, 33
TILE = 46


def rom():
    """the ROM as the library reads it: 32 bytes, a text of 96, and a CRC32 at the end. The text is ours."""
    text = b"shuttle=ttsky26c\nrepo=-\ncommit=-\n"
    b = b"\x78\x78" + bytes(30) + text + bytes(96 - len(text)) + bytes(124)
    return b + binascii.crc32(b).to_bytes(4, "little")


class Net:
    # what start.py can set: a multiplexer that does not count, input switches that are on, a board without
    # the pull on the clock button's line (revision 3.2), pins that stay high when they were driven high, by either side,
    # and nothing drives or pulls them any more (the RP2350's erratum E9 can leave a pad so), and the reset button,
    # down for 40 changes of the pins after that many of them (some clocks: the tile takes a reset at a clock's edge)
    stuck, switches, rev32, held, press = 0, 0, 0, 0, 0

    def __init__(self):
        self.out = self.oe = self.up = 0  # the RP2350's side, one bit for each GPIO
        self.high = self.kept = 0  # with `held`: driven high at the last look; let go from high, and not driven since
        self.down = False  # the reset button
        self.pwm, self.pwm_level = 0, 0  # the clock pin belongs to the PWM; its level
        self.pulls = {RST: 1, ENA: 0, SEL_RST: 0, FPGA: 0, BUTTON: 0}  # resistors on the board
        self.chip_out = self.chip_oe = 0
        self.count = self.inc = 0
        self.at, self.old_clk, self.old_rst = [0, 0], 0, 0  # the address of the ROM, the factory test's counter
        self.rom = rom()
        self.both, self.asks, self.x_before, self.x_after, self.was_reset = {}, 0, 0, 0, False
        self.last = None
        self.to, self.back = open("/to_chip", "w"), open("/from_chip")

    def level(self, g):
        b = 1 << g
        if g == RST and self.down:
            return 0
        if g == CLK and self.pwm:
            return self.pwm_level
        if self.oe & b:
            return self.out >> g & 1
        if self.chip_oe & b:
            return self.chip_out >> g & 1
        if g in self.pulls and not (g == BUTTON and self.rev32):
            return self.pulls[g]
        if self.kept & b:
            return 1
        if UI <= g < UI + 8 and self.switches >> (g - UI) & 1:
            return 1
        return self.up >> g & 1

    def levels(self, first=0, width=48):
        v = 0
        for n in range(width):
            v |= self.level(first + n) << n
        return v

    def tile(self, *pins):
        """ui, uio, clk, rst_n of our tile -> uo_out, uio_out, uio_oe"""
        if pins != self.last:
            if pins[2] and not pins[3] and not (self.last and self.last[2]):
                self.was_reset = True
            self.last = pins
            self.asks += 1
            self.to.write("%x %x %x %x\n" % pins)
            self.to.flush()
            w = self.back.readline().split()
            if len(w) != 4 or w[0] != "PINS":
                raise SystemExit("the simulator said %r" % w)
            if "x" in "".join(w).lower():
                self.x_after += self.was_reset
                self.x_before += not self.was_reset
            self.answer = [int(c.lower().replace("x", "5"), 16) for c in w[1:]]
        return self.answer

    def design(self, n):
        """uo_out, uio_out, uio_oe of design n; the inputs of a design that is not selected are zero"""
        ui, uio, clk, rst = self.levels(UI, 8), self.levels(UIO, 8), self.level(CLK), self.level(RST)
        if n == TILE:
            return self.tile(ui, uio, clk, rst)
        self.tile(0, 0, 0, 0)
        rise, fall = clk and not self.old_clk, self.old_rst and not rst
        self.old_clk, self.old_rst = clk, rst
        if n == 0:
            self.at[0] = 0 if fall else self.at[0] + rise & 255
            return self.rom[ui if rst else self.at[0]], 0, 0
        if n == 1:
            self.at[1] = self.at[1] + rise & 255 if rst else 0
            if ui & 1:
                return (self.at[1], self.at[1], 255) if rst else (ui, 0, 0)
            return uio if rst else ui, 0, 0
        return 0, 0, 0

    def keep(self):
        """with `held`: what was driven high and is driven by nobody now stays high"""
        clk = 1 << CLK if self.pwm else 0
        self.kept = (self.kept | self.high) & ~(self.oe | self.chip_oe | clk)
        self.high = (self.oe & self.out | ~self.oe & self.chip_oe & self.chip_out) & ~clk | clk * self.pwm_level

    def settle(self):
        """after each change on the RP2350's side"""
        self.down = 0 < self.press <= self.asks < self.press + 40
        if self.down and self.oe & self.out & 1 << RST:
            self.both[RST] = self.both.get(RST, 0) + 1
        inc = self.level(SEL_INC)
        if not self.level(SEL_RST):
            self.count = 0
        elif inc and not self.inc and not self.stuck:
            self.count += 1
        self.inc = inc
        for _ in range(8):
            if self.held:
                self.keep()
            chip = 0, 0
            if self.level(ENA):
                uo, uio, oe = self.design(self.count)
                chip = uo << UO | uio << UIO, 0xFF << UO | oe << UIO
            else:
                self.tile(0, 0, 0, 0)
            if chip == (self.chip_out, self.chip_oe):
                break
            self.chip_out, self.chip_oe = chip
        else:
            raise SystemExit("the pins do not settle")
        for g in range(48):
            if self.oe & self.chip_oe & 1 << g:
                self.both[g] = self.both.get(g, 0) + 1

    def set(self, out=None, oe=None):
        self.out = self.out if out is None else out
        self.oe = self.oe if oe is None else oe
        self.settle()

    def clocks(self, n=500):
        """some clocks of the PWM; the last one stays high"""
        for k in range(2 * n if self.pwm else 0):
            self.pwm_level = k & 1
            self.settle()


NET = Net()
