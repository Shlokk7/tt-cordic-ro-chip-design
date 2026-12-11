# SPDX-FileCopyrightText: © 2026 Shlok Nagori
# SPDX-License-Identifier: Apache-2.0
#
# Tests for tt_um_shlok_cordic_ro.
#
#   test_reset_state        pins and flags look right after reset
#   test_cordic_key_angles  0, 45, 90, 135, ... degrees give the textbook values
#   test_cordic_all_angles  all 256 angles: bit-exact vs a Python model, and
#                           within 1 step of the true sin/cos
#   test_cordic_timing      done drops on start, rises after the expected
#                           number of cycles, and results then stay put
#   test_ring_oscillators   both rings give the expected counts (RTL only)
#   test_ring_overflow      the overflow flag works (RTL only)

import math
import os

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

CLOCK_PERIOD_NS = 20  # 50 MHz, same as CLOCK_PERIOD in src/config.json

# Gate-level runs use the real chip cells. Their simulation models have no
# gate delays, so a running ring oscillator would hang the simulator. The
# ring tests therefore only run on the RTL (behavioural) model.
GATE_LEVEL = os.environ.get("GATES") == "yes"

# Pin numbers on uio (must match src/project.v)
CORDIC_START = 0
RO_START = 1
OUT_SEL_SHIFT = 2
RO_OVERFLOW = 5
CORDIC_DONE = 6
RO_DONE = 7

OUT_COS, OUT_SIN, OUT_COUNT_LO, OUT_COUNT_HI = 0, 1, 2, 3


# ---------------------------------------------------------------------------
# Bit-accurate Python model of src/cordic.v
# (Python's >> on negative ints is an arithmetic shift, same as Verilog >>>)
# ---------------------------------------------------------------------------
STEP_ANGLES = [512, 302, 160, 81, 41, 20, 10, 5, 3, 1]  # atan(2^-i), 4096/turn
X_START = 617  # 127 * 2^3 / K


def cordic_model(angle):
    """Return (cos, sin) exactly as the hardware computes them."""
    flip = ((angle >> 7) ^ (angle >> 6)) & 1
    low7 = angle & 0x7F
    if low7 & 0x40:  # read the low 7 bits as a signed number
        low7 -= 128
    z = low7 << 4
    x = -X_START if flip else X_START
    y = 0
    for i, step_angle in enumerate(STEP_ANGLES):
        if z >= 0:
            x, y, z = x - (y >> i), y + (x >> i), z - step_angle
        else:
            x, y, z = x + (y >> i), y - (x >> i), z + step_angle
        # The hardware registers are 12-bit signed; make sure we never overflow
        assert -2048 <= x < 2048 and -2048 <= y < 2048 and -2048 <= z < 2048

    def round_and_clamp(v):
        return max(-127, min(127, (v + 4) >> 3))

    return round_and_clamp(x), round_and_clamp(y)


def true_values(angle):
    theta = angle / 256 * 2 * math.pi
    return 127 * math.cos(theta), 127 * math.sin(theta)


# ---------------------------------------------------------------------------
# Helpers for driving the pins
# ---------------------------------------------------------------------------
class Driver:
    """Keeps track of uio_in so that changing one pin leaves the rest alone."""

    def __init__(self, dut):
        self.dut = dut
        self.uio = 0
        self.clock = None

    def set_clock(self, period_ns):
        """Start the clock, or change its speed if it is already running."""
        if self.clock is not None:
            self.clock.stop()
        self.clock = Clock(self.dut.clk, period_ns, unit="ns")
        self.clock.start()

    def _write_uio(self):
        self.dut.uio_in.value = self.uio

    async def reset(self):
        self.set_clock(CLOCK_PERIOD_NS)
        self.dut.ena.value = 1
        self.dut.ui_in.value = 0
        self.uio = 0
        self._write_uio()
        self.dut.rst_n.value = 0
        await ClockCycles(self.dut.clk, 10)
        self.dut.rst_n.value = 1
        await ClockCycles(self.dut.clk, 2)

    async def press(self, pin):
        """Hold a START pin high for 4 cycles, then release it."""
        self.uio |= 1 << pin
        self._write_uio()
        await ClockCycles(self.dut.clk, 4)
        self.uio &= ~(1 << pin)
        self._write_uio()

    def flag(self, pin):
        return (int(self.dut.uio_out.value) >> pin) & 1

    async def wait_for(self, pin, max_cycles):
        for _ in range(max_cycles):
            if self.flag(pin):
                return
            await ClockCycles(self.dut.clk, 1)
        raise AssertionError(f"uio_out[{pin}] never went high")

    async def read(self, which, signed=False):
        """Select an output with OUT_SEL and read uo_out."""
        self.uio = (self.uio & ~(0b11 << OUT_SEL_SHIFT)) | (which << OUT_SEL_SHIFT)
        self._write_uio()
        await ClockCycles(self.dut.clk, 1)
        value = int(self.dut.uo_out.value)
        if signed and value >= 128:
            value -= 256
        return value

    async def cordic(self, angle):
        """Run one sin/cos calculation and return (cos, sin)."""
        self.dut.ui_in.value = angle
        await self.press(CORDIC_START)
        await self.wait_for(CORDIC_DONE, 50)
        cos = await self.read(OUT_COS, signed=True)
        sin = await self.read(OUT_SIN, signed=True)
        return cos, sin

    async def measure_ring(self, long_ring, window_sel):
        """Run one ring measurement and return (count, overflow)."""
        self.dut.ui_in.value = (window_sel << 1) | int(long_ring)
        await self.press(RO_START)
        await self.wait_for(RO_DONE, (64 << (2 * window_sel)) + 50)
        low = await self.read(OUT_COUNT_LO)
        high = await self.read(OUT_COUNT_HI)
        return (high << 8) | low, self.flag(RO_OVERFLOW)


# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------
@cocotb.test()
async def test_reset_state(dut):
    drv = Driver(dut)
    await drv.reset()
    assert int(dut.uio_oe.value) == 0b1110_0000, "uio[7:5] should be outputs"
    assert drv.flag(CORDIC_DONE) == 0
    assert drv.flag(RO_DONE) == 0
    assert drv.flag(RO_OVERFLOW) == 0
    assert await drv.read(OUT_COUNT_LO) == 0
    assert await drv.read(OUT_COUNT_HI) == 0


@cocotb.test()
async def test_cordic_key_angles(dut):
    drv = Driver(dut)
    await drv.reset()
    # angle code: (expected cos, expected sin), allowing 1 step of error
    cases = {
        0: (127, 0),      #   0 deg
        32: (90, 90),     #  45 deg  (127 * 0.7071 = 89.8)
        64: (0, 127),     #  90 deg
        96: (-90, 90),    # 135 deg
        128: (-127, 0),   # 180 deg
        160: (-90, -90),  # 225 deg
        192: (0, -127),   # 270 deg
        224: (90, -90),   # 315 deg
    }
    for angle, (want_cos, want_sin) in cases.items():
        cos, sin = await drv.cordic(angle)
        degrees = angle * 360 / 256
        dut._log.info(f"{degrees:5.1f} deg: cos={cos:4d} sin={sin:4d}")
        assert abs(cos - want_cos) <= 1, f"cos({degrees}) = {cos}, want {want_cos}"
        assert abs(sin - want_sin) <= 1, f"sin({degrees}) = {sin}, want {want_sin}"


@cocotb.test()
async def test_cordic_all_angles(dut):
    drv = Driver(dut)
    await drv.reset()
    worst = 0.0
    for angle in range(256):
        cos, sin = await drv.cordic(angle)
        model_cos, model_sin = cordic_model(angle)
        assert (cos, sin) == (model_cos, model_sin), (
            f"angle {angle}: hardware gave ({cos}, {sin}), "
            f"model says ({model_cos}, {model_sin})"
        )
        true_cos, true_sin = true_values(angle)
        worst = max(worst, abs(cos - true_cos), abs(sin - true_sin))
    dut._log.info(f"Worst error vs true sin/cos: {worst:.3f} steps (1 step = 1/127)")
    assert worst < 1.0


@cocotb.test()
async def test_cordic_timing(dut):
    drv = Driver(dut)
    await drv.reset()
    await drv.cordic(10)  # make done = 1 first
    assert drv.flag(CORDIC_DONE) == 1

    # Start a new calculation and watch done fall, then rise again.
    dut.ui_in.value = 50
    await drv.press(CORDIC_START)  # 4 cycles; the start pulse lands inside these
    assert drv.flag(CORDIC_DONE) == 0, "done should drop when a new start arrives"
    cycles = 0
    while not drv.flag(CORDIC_DONE):
        await ClockCycles(dut.clk, 1)
        cycles += 1
        assert cycles < 20, "CORDIC took too long"
    dut._log.info(f"done rose {cycles} cycles after START was released")

    # The results must hold steady while nothing new is started,
    # even if ui_in changes.
    first = await drv.read(OUT_SIN, signed=True)
    dut.ui_in.value = 200
    await ClockCycles(dut.clk, 30)
    assert await drv.read(OUT_SIN, signed=True) == first
    assert first == cordic_model(50)[1]


@cocotb.test(skip=GATE_LEVEL)
async def test_ring_oscillators(dut):
    drv = Driver(dut)
    await drv.reset()

    # The simulation model pretends each gate takes 50 ps, so a ring of N
    # gates has a period of 2 * N * 0.05 ns.
    window_cycles = 256  # window_sel = 1
    window_ns = window_cycles * CLOCK_PERIOD_NS

    results = {}
    for name, long_ring, stages in (("short", False, 31), ("long", True, 61)):
        count, overflow = await drv.measure_ring(long_ring, window_sel=1)
        expected = window_ns / (2 * stages * 0.05)
        dut._log.info(f"{name} ring ({stages} gates): count={count}, expected about {expected:.0f}")
        assert overflow == 0
        assert abs(count - expected) <= 3, f"{name} ring count {count} far from {expected:.0f}"
        results[name] = count

    # Work out the gate delay the same way you would on the real chip.
    f_clk = 1e9 / CLOCK_PERIOD_NS
    period_short = window_cycles / (results["short"] * f_clk)
    period_long = window_cycles / (results["long"] * f_clk)
    gate_delay_ps = (period_long - period_short) / (2 * (61 - 31)) * 1e12
    dut._log.info(f"Gate delay from the two rings: {gate_delay_ps:.1f} ps (model uses 50 ps)")
    assert abs(gate_delay_ps - 50) < 2

    # The count must stay readable (and unchanged) after the measurement.
    await ClockCycles(dut.clk, 100)
    low = await drv.read(OUT_COUNT_LO)
    high = await drv.read(OUT_COUNT_HI)
    assert (high << 8) | low == results["long"]


@cocotb.test(skip=GATE_LEVEL)
async def test_ring_overflow(dut):
    drv = Driver(dut)
    await drv.reset()
    # Longest window (4096 cycles = 81.92 us) on the short ring (3.1 ns period)
    # gives about 26,400 counts: no overflow.
    count, overflow = await drv.measure_ring(long_ring=False, window_sel=3)
    dut._log.info(f"4096-cycle window: count={count}, overflow={overflow}")
    assert overflow == 0 and 26000 < count < 27000

    # Slow the clock to 100 ns. The same 4096-cycle window now lasts
    # 409.6 us, which is about 132,000 ring periods: more than 65535.
    drv.set_clock(100)
    count, overflow = await drv.measure_ring(long_ring=False, window_sel=3)
    dut._log.info(f"409.6 us window: count={count}, overflow={overflow}")
    assert overflow == 1

    # A fresh measurement clears the flag again.
    drv.set_clock(CLOCK_PERIOD_NS)
    count, overflow = await drv.measure_ring(long_ring=False, window_sel=0)
    assert overflow == 0 and count > 0
