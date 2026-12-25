"""MicroPython's `machine` on the RP2350, as far as the board's library uses it, over net.py"""

from net import CLK, NET

LOW, HIGH = 0xFFFFFFFF, 0xFFFF


class Mem32:
    """the GPIO registers of the SIO (RP2350 datasheet, 3.1.11); any other address is an error"""

    def __getitem__(self, address):
        r = address - 0xD0000000
        high = r in (0x08, 0x14, 0x34)
        r -= 4 * high
        if r not in (0x04, 0x10, 0x30):
            raise ValueError("read of %x" % address)
        v = NET.levels() if r == 0x04 else NET.out if r == 0x10 else NET.oe
        return v >> 32 & HIGH if high else v & LOW

    def __setitem__(self, address, v):
        r = address - 0xD0000000
        high = r >> 2 & 1
        r -= 4 * high
        if not 0 <= v <= LOW:
            raise ValueError("%x to %x" % (v, address))
        w, mask = (v << 32, HIGH << 32) if high else (v, LOW)
        if r == 0x10:
            NET.set(out=NET.out & ~mask | w)
        elif r == 0x18:
            NET.set(out=NET.out | w)
        elif r == 0x20:
            NET.set(out=NET.out & ~w)
        elif r == 0x28:
            NET.set(out=NET.out ^ w)
        elif r == 0x30:
            NET.set(oe=NET.oe & ~mask | w)
        else:
            raise ValueError("write of %x" % address)


mem32 = Mem32()


class Pin:
    IN, OUT, OPEN_DRAIN, PULL_UP, PULL_DOWN, IRQ_FALLING, IRQ_RISING = 0, 1, 2, 1, 2, 4, 8

    def __init__(self, id, mode=-1, pull=-1):
        if type(id) != int or not 0 <= id < 48:
            raise ValueError("invalid pin")
        self.id, self.bit = id, 1 << id
        self.init(mode, pull)

    def init(self, mode=-1, pull=-1):
        if pull != -1:
            NET.up = NET.up | self.bit if pull == Pin.PULL_UP else NET.up & ~self.bit
        if mode != -1:
            if self.id == CLK:
                NET.pwm = 0  # each of the two modes gives the pin back to software
            NET.set(oe=NET.oe | self.bit if mode == Pin.OUT else NET.oe & ~self.bit)

    def value(self, v=None):
        if v is None:
            return NET.level(self.id)
        NET.set(out=NET.out | self.bit if v else NET.out & ~self.bit)

    def __call__(self, v=None):
        return self.value(v)

    def toggle(self):
        self.value(not NET.out & self.bit)

    def irq(self, handler=None, trigger=0):
        pass


class PWM:
    def __init__(self, pin):
        self.f, self.clock = 0, pin.id == CLK
        if self.clock:
            NET.pwm = 1

    def freq(self, f=None):
        if f is None:
            return self.f
        self.f = f

    def duty_u16(self, d):
        if self.clock:
            NET.clocks()

    def deinit(self):
        if self.clock:
            NET.clocks()  # and then the pin stays with the PWM, at the level it has


class Timer:
    PERIODIC = 1

    def init(self, period, mode, callback):
        pass

    def deinit(self):
        pass


class ADC:
    def __init__(self, pin):
        pass


frequency = [150000000]


def freq(f=None):
    if f is None:
        return frequency[0]
    if type(f) != int:
        raise TypeError("can't convert float to int")
    frequency[0] = f
